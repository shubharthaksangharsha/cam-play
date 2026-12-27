# Cam Play

Live global V4L2 camera controls for [Omarchy](https://omarchy.org) — zoom, pan, tilt, focus, exposure, white balance, and image tuning with a live preview.

Because changes are applied directly to the V4L2 hardware/driver controls (`v4l2-ctl`), every app using the camera (Google Meet, Chrome, Firefox, OBS, Zoom) sees the updates live.

## Install

This is a normal Omarchy shell plugin (`manifest.json` at the root):

```bash
omarchy plugin add https://github.com/shubharthaksangharsha/cam-play --enable
~/.config/omarchy/plugins/cam.play/install.sh
```

Open **Trigger → Hardware → Cam Play**, launch **Cam Play** from the app launcher, or run `cam-play`.

## Preview & Google Meet

- When Cam Play opens, it shows a live preview from the selected camera.
- Scroll wheel on the preview zooms in/out; dragging pans/tilts.
- Press `Esc` (or click **Done** / **Preview: Off**) to immediately release the camera stream so Google Meet or `facecam-lock` can use it.
- Even if Google Meet is already streaming your camera, all sliders in Cam Play still update your live Meet feed globally in real time.

## CLI / JSON API

```bash
cam-play api get
cam-play api set '{"device":"/dev/video0","controls":{"zoom_absolute":200}}'
cam-play api save '{"device":"/dev/video0","profile":"default"}'
cam-play api load '{"device":"/dev/video0","profile":"default"}'
cam-play api reset '{"device":"/dev/video0"}'
```
