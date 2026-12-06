# fp5_demo

A small demo and test app for KloubiX Smartphone OS on the Fairphone 5.

It has four pages:

- **Animation**: shows frames per second. About 60 or more means smooth GPU rendering.
- **Touch**: draw with one or more fingers. Shows how many fingers touch at once.
- **Input**: a text field to test the on-screen keyboard.
- **Info**: screen size, pixel ratio, kernel, Wayland variables, and which GPU device files (`/dev/dri/...`) the app has open. An open `renderD128` means the app uses the GPU driver.

## First time: make the Linux files

The `linux/` folder is made by Flutter and is not in git. Make it once, in the repo folder on the Mac. This uses the `fp5-flutter` Docker image (`./fp5 flutter-deploy` builds it the first time; it fails at the build step without `linux/`, which is fine):

```sh
docker run --rm --platform linux/arm64 -v "$PWD/examples/fp5_demo":/app -w /app fp5-flutter:latest \
  flutter create --platforms=linux --project-name fp5_demo .
```

`flutter create` keeps `lib/main.dart` and the other files that are already there.

## Build and copy to the phone

The phone needs phase 3 (`sudo fp5-phase 3`).

```sh
./fp5 flutter-deploy examples/fp5_demo
```

Then start "fp5_demo" from the Phosh app list.
