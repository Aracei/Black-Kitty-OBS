"""Black Kitty local-only webcam bridge. Preview is opt-in, over loopback only, and never stored."""
import argparse
import asyncio
import base64
import hashlib
import hmac
from http import HTTPStatus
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
FIELDS = ('roll', 'yaw', 'pitch', 'blinkL', 'blinkR', 'gazeX', 'gazeY', 'jaw', 'squintL', 'squintR')
lock = threading.Lock()
latest = ({'v': 1, 'face': False, 'status': 'starting'}, time.monotonic())
stop = threading.Event()
MODES = ('dshow-native', 'dshow-mjpg', 'msmf-native', 'auto-native')
selection = ('', 'auto')
preview_clients = set()
cameras = []
default_device = ''
last_good_mode = {}


def enumerate_devices(cv2):
    from cv2_enumerate_cameras import enumerate_cameras
    devices = {}
    backends = (cv2.CAP_DSHOW, cv2.CAP_MSMF) if sys.platform == 'win32' else (cv2.CAP_ANY,)
    for backend in backends:
        for camera in enumerate_cameras(backend):
            identity = str(camera.path or f'{camera.name}:{camera.index}').casefold()
            if sys.platform == 'win32' and '#{' in identity:
                # The same Windows device has different capture interface GUIDs.
                identity = identity.rsplit('#{', 1)[0]
            key = hashlib.sha256(identity.encode()).hexdigest()[:24]
            device = devices.setdefault(key, {'id': key, 'name': camera.name, 'indices': {}})
            device['indices'][backend] = camera.index
    return devices


def preview_control(event):
    # A raw pipe can block during shutdown without locking Python's buffered stdin.
    with open(sys.stdin.fileno(), 'rb', buffering=0, closefd=False) as pipe:
        for line in pipe:
            if line.strip() == b'preview-on':
                event.set()
            else:
                event.clear()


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
         'blinkL': s('eyeBlinkRight'), 'blinkR': s('eyeBlinkLeft'), 'gazeX': clamp(gx,-1,1), 'gazeY': clamp(gy,-1,1), 'jaw': s('jawOpen'), 'squintL': s('eyeSquintRight'), 'squintR': s('eyeSquintLeft'),
         'wideL': s('eyeWideRight'), 'wideR': s('eyeWideLeft'), 'brow': s('browInnerUp'),
         'smile': (s('mouthSmileLeft')+s('mouthSmileRight'))/2}
    if not all(math.isfinite(out[k]) for k in FIELDS): return {'face': False,'status':'invalid frame'}
    return out

def download_model():
    if MODEL.exists() and MODEL.stat().st_size>1000000 and zipfile.is_zipfile(MODEL): return
    if FROZEN: raise RuntimeError('Bundled model missing or corrupt. Extract the complete release ZIP again.')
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
    preview_enabled = threading.Event()
    if args.managed:
        threading.Thread(target=preview_control, args=(preview_enabled,), daemon=True).start()
    cap=None
    mode=args.worker
    backend={'dshow-native':cv2.CAP_DSHOW,'dshow-mjpg':cv2.CAP_DSHOW,'msmf-native':cv2.CAP_MSMF,'auto-native':cv2.CAP_ANY}[mode]
    try:
        camera_index = args.camera
        camera_name = ''
        if args.managed:
            devices = enumerate_devices(cv2)
            emit('selecting camera', cameras=[{'id': d['id'], 'name': d['name']} for d in devices.values()])
            # If no device is pinned yet, choose a physical camera. Virtual
            # inputs remain available through explicit selection in the UI.
            selected = devices.get(args.device) if args.device else next(
                (device for device in devices.values() if 'virtual' not in device['name'].casefold()), None)
            if selected is not None:
                emit('selected camera', selectedDevice=selected['id'])
            if selected is None:
                raise RuntimeError('selected camera disconnected' if args.device else 'no camera detected')
            if backend not in selected['indices']:
                raise RuntimeError('selected camera unavailable in '+mode)
            camera_index = selected['indices'][backend]
            camera_name = selected['name']
        print(f'Worker PID={os.getpid()} parent={os.getppid()} cwd={os.getcwd()} mode={mode} camera={camera_index} {camera_name!r} preview={args.preview} managed={args.managed} DSHOW={os.getenv("OPENCV_VIDEOIO_PRIORITY_LIST")} MSMF={os.getenv("OPENCV_VIDEOIO_PRIORITY_MSMF")}', file=sys.stderr, flush=True)
        emit('opening camera '+str(camera_index)+' / '+mode)
        cap=cv2.VideoCapture(camera_index,backend)
        if not cap.isOpened(): raise RuntimeError('camera not available')
        if mode=='dshow-mjpg':
            emit('setting MJPG 640x480')
            size_ok = (cap.set(cv2.CAP_PROP_FRAME_WIDTH, 640), cap.set(cv2.CAP_PROP_FRAME_HEIGHT, 480))
            codec_ok = cap.set(cv2.CAP_PROP_FOURCC, cv2.VideoWriter_fourcc(*'MJPG'))
            print(f'Camera property results: size={size_ok}, MJPG={codec_ok}', file=sys.stderr, flush=True)
        # Do not force resolution/FPS in native mode. Some cameras negotiate
        # a broken format when the old tracker requests all three properties.
        emit('initializing face model / '+mode)
        options=mp.tasks.vision.FaceLandmarkerOptions(base_options=mp.tasks.BaseOptions(model_asset_buffer=MODEL.read_bytes()),running_mode=mp.tasks.vision.RunningMode.VIDEO,num_faces=1,output_face_blendshapes=True,min_face_detection_confidence=.5,min_face_presence_confidence=.5,min_tracking_confidence=.5)
        last_ts=-1; failures=0; invalid=0; first=True
        next_preview = 0
        frames = 0
        fps_window = time.monotonic()
        processing_fps = 0
        metadata = {}
        signature, last_change = None, time.monotonic()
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
                if camera_name and 'virtual' not in camera_name.casefold():
                    current_signature = sample.tobytes()
                    if current_signature != signature:
                        signature, last_change = current_signature, start
                    elif start - last_change > 3:
                        raise RuntimeError('camera stopped delivering new frames')
                h,w=frame.shape[:2]
                capture_width, capture_height = w, h
                if w>640: frame=cv2.resize(frame,(640,round(h*640/w))); h,w=frame.shape[:2]
                if first: emit('processing first camera frame / '+mode)
                rgb=cv2.cvtColor(frame,cv2.COLOR_BGR2RGB)
                ts=max(last_ts+1,int(start*1000));last_ts=ts
                result=tracker.detect_for_video(mp.Image(image_format=mp.ImageFormat.SRGB,data=rgb),ts)
                data=measure(result,w,h); data['status']+=' / '+mode
                data['frame']=True
                if first:
                    try:
                        fourcc=int(cap.get(cv2.CAP_PROP_FOURCC))
                        codec=''.join(chr((fourcc >> (8*i)) & 255) for i in range(4))
                    except Exception:
                        codec='unknown'
                    fps = cap.get(cv2.CAP_PROP_FPS)
                    metadata = {'mode': mode, 'name': camera_name, 'width': capture_width,
                                'height': capture_height, 'format': codec.strip(chr(0)) or '—',
                                'nominalFps': fps if math.isfinite(fps) and fps > 0 else 0}
                    print(f'Camera negotiated {metadata}; BGR sample min={sample.min()}, max={sample.max()}, std={sample.std():.1f}', file=sys.stderr, flush=True)
                    first=False
                frames += 1
                if start - fps_window >= 1:
                    processing_fps = round(frames/(start-fps_window), 1)
                    fps_window, frames = start, 0
                data['camera'] = {**metadata, 'processingFps': processing_fps}
                if preview_enabled.is_set() and start >= next_preview:
                    next_preview = start + .2
                    small = cv2.resize(frame, (320, max(1, round(320*h/w))))
                    ok, encoded = cv2.imencode('.jpg', small, [cv2.IMWRITE_JPEG_QUALITY, 65])
                    if ok:
                        data['preview'] = base64.b64encode(encoded.tobytes()).decode('ascii')
                print('BKFRAME '+json.dumps(data,allow_nan=False),flush=True)
                if args.preview:
                    display=cv2.flip(frame,1)
                    cv2.putText(display,'Face found' if data['face'] else 'No face',(12,26),cv2.FONT_HERSHEY_SIMPLEX,.7,(80,220,80) if data['face'] else (0,100,255),2)
                    cv2.imshow('Black Kitty - local camera preview (Q to close)',display)
                    if cv2.waitKey(1)&255==ord('q'): return
                time.sleep(max(0,1/args.fps-(time.monotonic()-start)))
    finally:
        if cap is not None: cap.release()
        if args.preview: cv2.destroyAllWindows()

def worker_command(args, mode, device):
    cmd=[sys.executable] if FROZEN else [sys.executable,str(Path(__file__).resolve())]
    return cmd+['--worker',mode,'--camera',str(args.camera),'--fps',str(args.fps)]+(['--preview'] if args.preview else [])+(['--managed', '--device='+device] if args.managed else [])

def run_candidate(args,mode,requested):
    global cameras, default_device
    # Isolate each backend's environment. Keep the known-good DirectShow
    # configuration for MJPG; allow MSMF only for its own fallback.
    env=os.environ.copy()
    for key in ('OPENCV_VIDEOIO_PRIORITY_MSMF','OPENCV_VIDEOIO_PRIORITY_LIST','OPENCV_VIDEOIO_DEBUG'):
        env.pop(key,None)
    if mode.startswith('dshow-'):
        env['OPENCV_VIDEOIO_PRIORITY_MSMF']='0'
        env['OPENCV_VIDEOIO_PRIORITY_LIST']='DSHOW'
    env['PYTHONUNBUFFERED']='1'
    env['PYTHONUTF8']='1'
    flags=getattr(subprocess,'CREATE_NO_WINDOW',0)
    publish({'face':False,'status':'starting camera worker / '+mode})
    proc=subprocess.Popen(worker_command(args,mode,requested[0] or default_device),stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE,stderr=sys.stderr,env=env,creationflags=flags)
    preview_sent = False
    slow_since = None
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
        while not stop.is_set() and requested == selection:
            preview_wanted = bool(preview_clients)
            if args.managed and preview_wanted != preview_sent and proc.poll() is None:
                try:
                    proc.stdin.write(b'preview-on\n' if preview_wanted else b'preview-off\n')
                    proc.stdin.flush()
                except BrokenPipeError:
                    return 'worker exited while changing preview'
                preview_sent = preview_wanted
            try: data=messages.get(timeout=.2)
            except queue.Empty: data={}
            if data is None:
                if args.preview and proc.wait(timeout=2)==0 and last_good is not None: stop.set();return 'preview closed'
                return 'worker exited: '+status
            now=time.monotonic()
            if data:
                status=str(data.get('status','unknown'))
                if 'cameras' in data:
                    cameras = data.pop('cameras')
                selected_device = data.pop('selectedDevice', '')
                if not requested[0] and selected_device:
                    default_device = selected_device
                if 'preview' in data:
                    data['previewId'] = time.monotonic_ns()
                if data.pop('frame',False):
                    last_good=now
                    deadline=now+5
                    observed = data.get('camera', {}).get('processingFps', 0)
                    if requested[1] == 'auto' and 0 < observed < 2:
                        slow_since = now if slow_since is None else slow_since
                        if now - slow_since > 5:
                            return 'camera delivers fewer than 2 frames per second (another application may be using it)'
                    else:
                        slow_since = None
                        if observed >= 2:
                            last_good_mode[requested[0]] = mode
                    publish(data)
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
        proc.stdin.close()
        proc.stdout.close()
        thread.join(timeout=1)

def camera_loop(args):
    while not stop.is_set():
        requested = selection
        device, mode = requested
        modes = ['dshow-native','dshow-mjpg','msmf-native'] if sys.platform=='win32' else ['auto-native']
        if mode != 'auto':
            modes = [mode]
        elif last_good_mode.get(device) in modes:
            modes.remove(last_good_mode[device])
            modes.insert(0, last_good_mode[device])
        errors = []
        for mode in modes:
            if stop.is_set() or requested != selection:
                break
            print('Trying camera mode: '+mode,flush=True)
            try:
                reason = run_candidate(args, mode, requested)
            except Exception as exc:
                reason = str(exc)
            if stop.is_set() or requested != selection:
                break
            errors.append(mode+': '+reason)
            print('Camera fallback: '+errors[-1],file=sys.stderr,flush=True)
        retry_at = time.monotonic()+3
        while not stop.is_set() and requested == selection and time.monotonic()<retry_at:
            publish({'face':False, 'status':'camera retry: '+'; '.join(errors)})
            stop.wait(.25)


def demo_loop(args):
    print('DEMO: simulated tracking, camera is not used.',flush=True); start=time.monotonic()
    while not stop.is_set():
        t=time.monotonic()-start; blink=1.0 if t%4<.22 else 0.
        publish({'face':t%16<13,'status':'demo','roll':10*math.sin(t*1.3),'yaw':.12*math.sin(t),'pitch':.35+.06*math.cos(t),'blinkL':blink,'blinkR':blink,'gazeX':.4*math.sin(t*2),'gazeY':.15*math.cos(t*2),'jaw':max(0,math.sin(t*5)),'squintL':.25,'squintR':.25})
        stop.wait(1/args.fps)

async def stream(ws):
    from websockets.exceptions import ConnectionClosed

    async def receive():
        global selection
        async for raw in ws:
            try:
                cmd = json.loads(raw)
                if not isinstance(cmd, dict):
                    continue
                if cmd.get('type') == 'camera':
                    device, mode = cmd.get('device'), cmd.get('mode')
                    if isinstance(device, str) and (not device or len(device) == 24 and all(c in '0123456789abcdef' for c in device)) and mode in (*MODES, 'auto'):
                        if (device, mode) != selection:
                            selection = (device, mode)
                            publish({'face': False, 'status': 'changing camera'})
                elif cmd.get('type') == 'preview':
                    if cmd.get('enabled') is True:
                        preview_clients.add(ws)
                    else:
                        preview_clients.discard(ws)
            except (ValueError, TypeError):
                continue

    receiver = asyncio.create_task(receive())
    last_preview = None
    try:
        while not stop.is_set() and not receiver.done():
            frame = dict(packet())
            image = frame.pop('preview', None)
            preview_id = frame.pop('previewId', None)
            if ws in preview_clients and image and preview_id != last_preview:
                frame['preview'] = image
                last_preview = preview_id
            frame['cameras'] = cameras
            await asyncio.wait_for(ws.send(json.dumps(frame,allow_nan=False,separators=(',',':'))),timeout=1)
            await asyncio.sleep(.04)
    except (TimeoutError, OSError, ConnectionClosed):
        pass
    finally:
        preview_clients.discard(ws)
        receiver.cancel()
        await asyncio.gather(receiver, return_exceptions=True)


async def main_async(args):
    from websockets.asyncio.server import serve
    def authorize(connection, request):
        path = request.path
        if args.token and not hmac.compare_digest(path.encode('utf-8'), ('/' + args.token).encode('ascii')):
            return connection.respond(HTTPStatus.FORBIDDEN, 'Unauthorized Black Kitty session')
        return None

    # The packaged process accepts only loopback clients with the current OBS session token.
    async with serve(stream,HOST,PORT,origins=[None,'null','file://','http://absolute','https://absolute'],process_request=authorize,max_size=1024,compression=None,close_timeout=1):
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
    options=mp.tasks.vision.FaceLandmarkerOptions(base_options=mp.tasks.BaseOptions(model_asset_buffer=MODEL.read_bytes()),running_mode=mp.tasks.vision.RunningMode.VIDEO,num_faces=1,output_face_blendshapes=True)
    with mp.tasks.vision.FaceLandmarker.create_from_options(options) as tracker:
        frame=np.zeros((480,640,3),dtype=np.uint8)
        tracker.detect_for_video(mp.Image(image_format=mp.ImageFormat.SRGB,data=frame),0)
    print('SELF-TEST OK: model loaded, blank frame processed, camera not used.',flush=True)

def main():
    parser=argparse.ArgumentParser(description='Black Kitty local webcam face tracker')
    parser.add_argument('--camera',type=int,default=0);parser.add_argument('--fps',type=int,choices=range(5,31),default=20,metavar='5..30');parser.add_argument('--preview',action='store_true');parser.add_argument('--demo',action='store_true')
    parser.add_argument('--managed',action='store_true',help=argparse.SUPPRESS)
    parser.add_argument('--device',default='',help=argparse.SUPPRESS)
    parser.add_argument('--self-test',action='store_true')
    parser.add_argument('--token', default='', help=argparse.SUPPRESS)
    parser.add_argument('--worker',choices=['dshow-native','dshow-mjpg','msmf-native','auto-native'],help=argparse.SUPPRESS)
    args=parser.parse_args()
    if not args.worker and not args.self_test and FROZEN and (len(args.token)!=64 or any(c not in '0123456789abcdef' for c in args.token)):
        parser.error('Launch the bundled tracker through Black Kitty in OBS.')
    try:
        if args.worker: camera_worker(args)
        elif args.self_test: self_test()
        else:
            args.managed = not args.preview and not args.demo
            asyncio.run(main_async(args))
    except KeyboardInterrupt: pass
    except Exception as exc:
        print(f'TRACKER ERROR: {exc}', file=sys.stderr, flush=True)
        if args.worker:
            print('BKFRAME '+json.dumps({'face': False, 'status': str(exc)[:400]}), flush=True)
        sys.exit(1)
    finally: stop.set()

if __name__=='__main__':
    if FROZEN and '--worker' not in sys.argv:
        # No camera frames or face data written to disk, only startup/errors.
        log=LOG_DIR / 'tracker.log'
        if log.exists() and log.stat().st_size>1024*1024: log.unlink()
        # Keep the stream open until interpreter shutdown (native libraries may log late).
        output=log.open('a',encoding='utf-8',buffering=1)
        sys.stdout=sys.stderr=output
        print(time.strftime('%Y-%m-%d %H:%M:%S')+' | Black Kitty 0.9.5',flush=True)
        main()
    else: main()

