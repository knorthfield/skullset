# Skullset

A simple native iOS tracker for Greyskull LP, phrakture's variant. No program choices, no clutter.

[Skullset on the App Store](https://apps.apple.com/app/id6819404778)

<img src="AppStore/screenshots/1-workout.png" width="260" alt="Skullset workout screen with Greyskull LP sets"> <img src="AppStore/screenshots/3-progress.png" width="260" alt="Skullset progress charts">

- **Workout A:** Overhead Press 3×5+, Chin-ups 3×5+, Squat 3×5+
- **Workout B:** Bench Press 3×5+, Barbell Row 3×5+, Deadlift 1×5+

Workouts alternate A and B. The last set of each lift is as many reps as possible.

## Progression

- All reps done: add 1 kg / 2.5 lb (upper body) or 2.5 kg / 5 lb (lower body).
- 10 or more reps on the last set: add double.
- Reps missed: deload 10%.
- Chin-ups track reps only.

Weights are rounded so you can load them with the plates you choose in Settings.

## Features

Rest timer with notification, plate calculator, history, progress charts, kg/lb, and Apple Health (reads bodyweight and steps, saves workouts), and Home Screen and Lock Screen widgets with daily steps.

## Bluetooth band

In Settings you can pair a Bluetooth band. Skullset downloads the band's history and saves it to Apple Health: sleep with stages, heart rate, resting heart rate, heart rate variability, respiratory rate, steps and the workouts that it finds. You can give each found workout a type. A found workout that overlaps a Skullset lifting session is not saved.

The values are estimates. Skullset is not a medical device. The band connects to one device at a time, so close its other app.

`Packages/BandKit` has the protocol decoders and the calculations. Bluetooth does not work in the simulator. A debug build has "Load sample data" in Settings, to test the Apple Health export without a band.

```sh
swift test --package-path Packages/BandKit
```

## FAQ

**Is there an app for Greyskull LP?**
Yes. Skullset tracks phrakture's Greyskull LP on iPhone. Get [Skullset on the App Store](https://apps.apple.com/app/id6819404778).

**Which Greyskull LP variant does Skullset use?**
Phrak's variant: Workout A and Workout B above, 3×5+, with the last set of each lift as many reps as possible.

**Does Skullset calculate the next weights?**
Yes. See [Progression](#progression).

## Build

Needs Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The project targets iOS 27.

```sh
xcodegen generate
open Skullset.xcodeproj
```

To run on a device, set your signing team. HealthKit needs it.

Not affiliated with Johnny Pain or Greyskull Nation.

## Licence

MIT. See [LICENSE](LICENSE).
