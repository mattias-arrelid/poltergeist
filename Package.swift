// swift-tools-version: 6.2

import PackageDescription

// Stricter than the language mode asks for: existential types are spelled
// `any`, and a member is only visible in a file that imports its module.
let strict: [SwiftSetting] = [
  .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
  name: "Poltergeist",
  platforms: [.macOS("27.0")],
  targets: [
    // Pure logic: no AppKit, no Accessibility. Everything here is unit-tested.
    .target(name: "PoltergeistCore", swiftSettings: strict),
    // The declaration of the one private function the app calls: a header, and
    // the empty source file SwiftPM wants in every target.
    .target(name: "AXPrivate"),
    // The menu bar agent: event monitoring, Accessibility calls, settings UI.
    .executableTarget(
      name: "Poltergeist",
      dependencies: ["PoltergeistCore", "AXPrivate"],
      swiftSettings: strict,
      // Resources/Info.plist inside the binary, as Xcode does for a command
      // line tool. The bare binary — run from Xcode, or copied out of the
      // bundle — then has the app's bundle identifier and version, and with
      // them its preferences domain. `dev.py bundle` copies the same file.
      linkerSettings: [
        .unsafeFlags([
          "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
          "-Xlinker", Context.packageDirectory + "/Resources/Info.plist",
        ])
      ]
    ),
    .testTarget(
      name: "PoltergeistCoreTests",
      dependencies: ["PoltergeistCore"],
      swiftSettings: strict
    ),
    // What the app decides without a window server: preferences in and out,
    // the inspector's log, wording.
    .testTarget(
      name: "PoltergeistTests",
      dependencies: ["Poltergeist", "PoltergeistCore"],
      swiftSettings: strict
    ),
  ],
  swiftLanguageModes: [.v6]
)
