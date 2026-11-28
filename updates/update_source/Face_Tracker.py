"""Black Kitty local-only webcam bridge. No image is transmitted or stored."""
import argparse
import asyncio
import json
import math
import os
import queue
import subprocess
import sys
import threading
import time
import urllib.request
import zipfile
from pathlib import Path

HOST, PORT = '127.0.0.1', 8765
ROOT = Path(__file__).resolve().parent
MODEL = ROOT / 'face_landmarker.task'
FROZEN = getattr(sys, 'frozen', False)
LOG_DIR = Path(sys.executable).resolve().parent if FROZEN else ROOT
MODEL_URL = 'https://storage.googleapis.com/mediapipe-models/face_landmarker/face_landmarker/float16/1/face_landmarker.task'
FIELDS = ('roll', 'yaw', 'pitch', 'blinkL', 'blinkR', 'gazeX', 'gazeY')
lock = threading.Lock()
latest = ({'v': 1, 'face': False, 'status': 'starting'}, time.monotonic())
stop = threading.Event()

def publish(data):
    global latest
    with lock:
        latest = ({'v': 1, **data}, time.monotonic())

def packet():
    with lock:
        data, timestamp = latest
    if time.monotonic() - timestamp > .65:
        return {'v': 1, 'face': False, 'status': 'stalled: '+str(data.get('status','unknown'))}
    return data

def clamp(x, low, high):
    return max(low, min(high, float(x)))

def measure(result, width, height):
    if not result.face_landmarks or not result.face_blendshapes:
        return {'face': False, 'status': 'no face'}
    lm = result.face_landmarks[0]
    def p(i):
        return (lm[i].x * width, lm[i].y * height)
    def mid(a, b):
        return ((a[0]+b[0])/2, (a[1]+b[1])/2)
    # Eye centres in image coordinates, NOT anatomical left/right.
    a, b = mid(p(33),p(133)), mid(p(362),p(263))
    dx,dy=b[0]-a[0],b[1]-a[1]
    distance=math.hypot(dx,dy)
    if distance < 15:
        return {'face': False, 'status': 'face too small'}
    ux,uy=dx/distance,dy/distance
    cx,cy=mid(a,b); nx,ny=p(1); nx-=cx; ny-=cy
    scores={c.category_name: c.score for c in result.face_blendshapes[0]}
    def s(key): return clamp(scores.get(key,0),0,1)
    # Image-right is subject-left. Positive gaze values mean image-right/down.
    gx=(s('eyeLookOutLeft')+s('eyeLookInRight')-s('eyeLookInLeft')-s('eyeLookOutRight'))/2
    gy=(s('eyeLookDownLeft')+s('eyeLookDownRight')-s('eyeLookUpLeft')-s('eyeLookUpRight'))/2
    out={'face': True, 'status': 'tracking', 'roll': clamp(math.degrees(math.atan2(dy,dx)),-90,90),
         'yaw': clamp((nx*ux+ny*uy)/distance,-1,1), 'pitch': clamp((-nx*uy+ny*ux)/distance,-1,2),
         'blinkL': s('eyeBlinkRight'), 'blinkR': s('eyeBlinkLeft'), 'gazeX': clamp(gx,-1,1), 'gazeY': clamp(gy,-1,1)}
    if not all(math.isfinite(out[k]) for k in FIELDS): return {'face': False,'status':'invalid frame'}
    return out

def download_model():
    if MODEL.exists() and MODEL.stat().st_size>1000000 and zipfile.is_zipfile(MODEL): return
    if FROZEN: raise RuntimeError('Bundled model missing or corrupt. Rebuild using Setup_Once.bat.')
    temp=MODEL.with_suffix('.download')
    print('Downloading official MediaPipe face model (first launch)...', flush=True)
    try:
        with urllib.request.urlopen(MODEL_URL, timeout=30) as response, temp.open('wb') as f:
            total=0
            while True:
                chunk=response.read(65536)
                if not chunk: break
                total+=len(chunk)
                if total>20*1024*1024: raise RuntimeError('Unexpected model size')
                f.write(chunk)
        if temp.stat().st_size<1000000 or not zipfile.is_zipfile(temp): raise RuntimeError('Invalid model file')
        temp.replace(MODEL)
    finally:
        temp.unlink(missing_ok=True)

def camera_worker(args):
    # Each backend runs in a separate process: a blocked native call can be killed.
    # Stdout is reserved for framed JSON; native diagnostics go to stderr.
    def emit(status, **extra):
        print('BKFRAME '+json.dumps({'face':False,'status':status,**extra},allow_nan=False),flush=True)
    emit('loading OpenCV / MediaPipe')
    import cv2
    import mediapipe as mp
    download_model()
    cap=None
    mode=args.worker
    backend={'dshow-native':cv2.CAP_DSHOW,'dshow-mjpg':cv2.CAP_DSHOW,'msmf-native':cv2.CAP_MSMF,'auto-native':cv2.CAP_ANY}[mode]
    try:
        emit('opening camera '+str(args.camera)+' / '+mode)
        cap=cv2.VideoCapture(args.camera,backend)
        if not cap.isOpened(): raise RuntimeError('camera not available')
        if mode=='dshow-mjpg':
            emit('setting MJPG 640x480')
            cap.set(cv2.CAP_PROP_FOURCC,cv2.VideoWriter_fourcc(*'MJPG'))
            cap.set(cv2.CAP_PROP_FRAME_WIDTH,640)
            cap.set(cv2.CAP_PROP_FRAME_HEIGHT,480)
        # Do not force resolution/FPS in native mode. Some cameras negotiate
        # a broken format when the old tracker requests all three properties.
        emit('initializing face model / '+mode)
        options=mp.tasks.vision.FaceLandmarkerOptions(base_options=mp.tasks.BaseOptions(model_asset_path=str(MODEL)),running_mode=mp.tasks.vision.RunningMode.VIDEO,num_faces=1,output_face_blendshapes=True,min_face_detection_confidence=.5,min_face_presence_confidence=.5,min_tracking_confidence=.5)
        last_ts=-1; failures=0; invalid=0; first=True
        with mp.tasks.vision.FaceLandmarker.create_from_options(options) as tracker:
            emit('reading first camera frame / '+mode)
            while True:
                start=time.monotonic(); ok,frame=cap.read()
                if not ok or frame is None or frame.size==0:
                    failures+=1
                    if failures>=15: raise RuntimeError('camera returned no frames')
                    emit('camera frame unavailable / '+mode);time.sleep(.1);continue
                failures=0
                if frame.ndim!=3 or frame.shape[2]!=3: raise RuntimeError('unexpected camera frame format')
                # Reject repeated exactly uniform frames, not ordinary dark scenes.
                sample=frame[::8,::8]
                if int(sample.max())==int(sample.min()):
                    invalid+=1
                    if invalid>=10: raise RuntimeError('camera returned uniform blank frames')
                    emit('blank camera frame / '+mode);time.sleep(.1);continue
                invalid=0
                h,w=frame.shape[:2]
                if w>640: frame=cv2.resize(frame,(640,round(h*640/w))); h,w=frame.shape[:2]
                if first: emit('processing first camera frame / '+mode)
                rgb=cv2.cvtColor(frame,cv2.COLOR_BGR2RGB)
                ts=max(last_ts+1,int(start*1000));last_ts=ts
                result=tracker.detect_for_video(mp.Image(image_format=mp.ImageFormat.SRGB,data=rgb),ts)
                data=measure(result,w,h); data['status']+=' / '+mode
                data['frame']=True
                print('BKFRAME '+json.dumps(data,allow_nan=False),flush=True)
                if first:
                    try:
                        fourcc=int(cap.get(cv2.CAP_PROP_FOURCC))
                        codec=''.join(chr((fourcc >> (8*i)) & 255) for i in range(4))
                    except Exception:
                        codec='unknown'
                    print(f'Camera frames processed: {mode}, {w}x{h}, codec={codec!r}', file=sys.stderr,flush=True);first=False
                if args.preview:
                    display=cv2.flip(frame,1)
                    cv2.putText(display,'Face found' if data['face'] else 'No face',(12,26),cv2.FONT_HERSHEY_SIMPLEX,.7,(80,220,80) if data['face'] else (0,100,255),2)
                    cv2.imshow('Black Kitty - local camera preview (Q to close)',display)
                    if cv2.waitKey(1)&255==ord('q'): return
                time.sleep(max(0,1/args.fps-(time.monotonic()-start)))
    finally:
        if cap is not None: cap.release()
        if args.preview: cv2.destroyAllWindows()

def worker_command(args, mode):
    cmd=[sys.executable] if FROZEN else [sys.executable,str(Path(__file__).resolve())]
    return cmd+['--worker',mode,'--camera',str(args.camera),'--fps',str(args.fps)]+(['--preview'] if args.preview else [])

def run_candidate(args,mode):
    # Isolate each backend's environment. Keep the known-good DirectShow
    # configuration for MJPG; allow MSMF only for its own fallback.
    env=os.environ.copy()
    for key in ('OPENCV_VIDEOIO_PRIORITY_MSMF','OPENCV_VIDEOIO_PRIORITY_LIST','OPENCV_VIDEOIO_DEBUG'):
        env.pop(key,None)
    if mode.startswith('dshow-'):
        env['OPENCV_VIDEOIO_PRIORITY_MSMF']='0'
        env['OPENCV_VIDEOIO_PRIORITY_LIST']='DSHOW'
    env['PYTHONUNBUFFERED']='1'
    flags=getattr(subprocess,'CREATE_NO_WINDOW',0)
    publish({'face':False,'status':'starting camera worker / '+mode})
    proc=subprocess.Popen(worker_command(args,mode),stdout=subprocess.PIPE,stderr=sys.stderr,env=env,creationflags=flags,bufsize=0)
    messages=queue.Queue()
    def reader():
        try:
            for line in iter(proc.stdout.readline,b''):
                if line.startswith(b'BKFRAME '):
                    try: messages.put(json.loads(line[8:]))
                    except (ValueError,UnicodeError): pass
        finally: messages.put(None)
    thread=threading.Thread(target=reader,daemon=True);thread.start()
    status='starting camera worker / '+mode; deadline=time.monotonic()+35; last_good=None; stage=status
    try:
        while not stop.is_set():
            try: data=messages.get(timeout=.2)
            except queue.Empty: data={}
            if data is None:
                if args.preview and proc.wait(timeout=2)==0 and last_good is not None: stop.set();return 'preview closed'
                return 'worker exited: '+status
            now=time.monotonic()
            if data:
                status=str(data.get('status','unknown'))
                if data.pop('frame',False):
                    last_good=now; deadline=now+5; publish(data)
                else:
                    if last_good is None and status!=stage:
                        # Give each initialization stage a deadline; repeat
                        # no-frame reports cannot keep a dead camera alive.
                        if 'unavailable' not in status and 'blank camera' not in status:
                            deadline=now+(30 if 'loading' in status or 'initializing' in status else 12)
                        stage=status
                    publish(data)
                if data.get('face') is False and last_good is None: print(status,flush=True) if status.startswith(('opening','initializing','reading first','processing first','loading','setting')) else None
            elif last_good is None:
                publish({'face':False,'status':status})
            elif now-last_good>.65:
                publish({'face':False,'status':'waiting for next frame / '+mode})
            if now>deadline: return 'timeout: '+status
        return 'stopped'
    finally:
        if proc.poll() is None:
            proc.kill()
        try: proc.wait(timeout=5)
        except subprocess.TimeoutExpired: print('Camera worker did not terminate promptly',file=sys.stderr,flush=True)
        proc.stdout.close()
        thread.join(timeout=1)

def camera_loop(args):
    modes=['dshow-mjpg','dshow-native','msmf-native'] if sys.platform=='win32' else ['auto-native']
    errors=[]
    for mode in modes:
        if stop.is_set(): return
        print('Trying camera mode: '+mode,flush=True)
        try: why=run_candidate(args,mode)
        except Exception as exc: why=str(exc)
        if stop.is_set(): return
        errors.append(mode+': '+why)
        print('Camera fallback: '+errors[-1],file=sys.stderr,flush=True)
        publish({'face':False,'status':errors[-1]})
        stop.wait(.5)
    # Keep server connected so the exact failure is shown in OBS, not just
    # disconnected. Toggle face capture to retry, or select another camera.
    msg='camera failed: '+'; '.join(errors)
    print(msg,file=sys.stderr,flush=True)
    while not stop.is_set():
        publish({'face':False,'status':msg});stop.wait(.25)

def demo_loop(args):
    print('DEMO: simulated tracking, camera is not used.',flush=True); start=time.monotonic()
    while not stop.is_set():
        t=time.monotonic()-start; blink=1.0 if t%4<.22 else 0.
        publish({'face':t%16<13,'status':'demo','roll':10*math.sin(t*1.3),'yaw':.12*math.sin(t),'pitch':.35+.06*math.cos(t),'blinkL':blink,'blinkR':blink,'gazeX':.4*math.sin(t*2),'gazeY':.15*math.cos(t*2)})
        stop.wait(1/args.fps)

async def stream(ws):
    # Read-only; no commands, audio, images or credentials.
    try:
        while not stop.is_set():
            await asyncio.wait_for(ws.send(json.dumps(packet(),allow_nan=False,separators=(',',':'))),timeout=1)
            await asyncio.sleep(.04)
    except Exception:
        pass

async def main_async(args):
    from websockets.asyncio.server import serve
    # OBS may use file:// or its http://absolute custom local-file origin.
    async with serve(stream,HOST,PORT,origins=[None,'null','file://','http://absolute','https://absolute','http://127.0.0.1:8000','http://localhost:8000'],max_size=1024,compression=None,close_timeout=1):
        print(f'Black Kitty Face Tracker: ws://{HOST}:{PORT} (local only)',flush=True)
        errors=[]
        def worker():
            try: (demo_loop if args.demo else camera_loop)(args)
            except Exception as exc:
                errors.append(str(exc))
                print(f'TRACKER ERROR: {exc}',file=sys.stderr,flush=True)
                publish({'face':False,'status':'camera or model error'})
            finally: stop.set()
        thread=threading.Thread(target=worker,daemon=True);thread.start()
        try:
            while not stop.is_set(): await asyncio.sleep(.1)
        finally:
            stop.set(); thread.join(timeout=3)
        if errors: raise RuntimeError(errors[0])

def self_test():
    import cv2
    import mediapipe as mp
    import numpy as np
    from websockets.asyncio.server import serve
    download_model()
    options=mp.tasks.vision.FaceLandmarkerOptions(base_options=mp.tasks.BaseOptions(model_asset_path=str(MODEL)),running_mode=mp.tasks.vision.RunningMode.VIDEO,num_faces=1,output_face_blendshapes=True)
    with mp.tasks.vision.FaceLandmarker.create_from_options(options) as tracker:
        frame=np.zeros((480,640,3),dtype=np.uint8)
        tracker.detect_for_video(mp.Image(image_format=mp.ImageFormat.SRGB,data=frame),0)
    print('SELF-TEST OK: model loaded, blank frame processed, camera not used.',flush=True)

def main():
    parser=argparse.ArgumentParser(description='Black Kitty local webcam face tracker')
    parser.add_argument('--camera',type=int,default=0);parser.add_argument('--fps',type=int,choices=range(5,31),default=20,metavar='5..30');parser.add_argument('--preview',action='store_true');parser.add_argument('--demo',action='store_true')
    parser.add_argument('--self-test',action='store_true')
    parser.add_argument('--worker',choices=['dshow-native','dshow-mjpg','msmf-native','auto-native'],help=argparse.SUPPRESS)
    args=parser.parse_args()
    try:
        if args.worker: camera_worker(args)
        elif args.self_test: self_test()
        else: asyncio.run(main_async(args))
    except KeyboardInterrupt: pass
    except Exception as exc: print(f'TRACKER ERROR: {exc}',file=sys.stderr);sys.exit(1)
    finally: stop.set()

if __name__=='__main__':
    if FROZEN and '--worker' not in sys.argv:
        # No camera frames or face data written to disk, only startup/errors.
        log=LOG_DIR / 'tracker.log'
        if log.exists() and log.stat().st_size>1024*1024: log.unlink()
        # Keep the stream open until interpreter shutdown (native libraries may log late).
        output=log.open('a',encoding='utf-8',buffering=1)
        sys.stdout=sys.stderr=output
        print(time.strftime('%Y-%m-%d %H:%M:%S')+' | Black Kitty 0.7.3',flush=True)
        main()
    else: main()

