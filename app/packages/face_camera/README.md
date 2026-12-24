# face_camera

Opens the front camera and, for every frame, reports the average colour of the forehead and cheeks.
Images are processed in memory on the phone; only these averages reach Dart.

| | Android | iOS |
|---|---|---|
| Camera | CameraX | AVFoundation |
| Face tracking | MediaPipe Face Landmarker (bundled model) | Apple Vision |
