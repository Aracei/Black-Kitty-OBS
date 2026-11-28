# Experimental face tracking v0.7.4

Archived source, not a supported release. Original Windows EXEs and bundled MediaPipe model are intentionally omitted from Git. Preserve the original 0.7.4 ZIP separately. The model URL is in `source/Face_Tracker.py`; the original build script expects `face_landmarker.task` beside it. The original source installer assumes the old package layout; it has not been adapted or re-tested.

On the tested C270, simultaneous camera access by OBS and the tracker impaired frame capture; freeing the camera restored detection. Hardware tests were reported by Codex. The visual output was not accepted. The active main branch uses no webcam.
