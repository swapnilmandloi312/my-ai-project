# Freefall Android | Swapnil AI Labs

An independent, Freefall-inspired native Android proof of concept. Not affiliated with or a port of the original Freefall project. Java 17, Android 8+ (API 26), target/compile SDK 35. No AI API key required. Android build and device behavior are not verified yet.

## Build the debug APK
On the freefall-android branch, check Actions for Build Android APK. Once it succeeds, download freefall-android-debug under Artifacts, extract app-debug.apk, and install on your Android phone. GitHub Actions usage is subject to your account quota. Alternatively, install Android Studio, SDK 35, JDK 17 and Gradle 8.9, then run gradle :app:assembleDebug. APK output: app/build/outputs/apk/debug/app-debug.apk. Debug APK is for testing, not Play Store distribution. Do not merge this isolated branch into main.

## Use
1. Open Freefall. Review the disclosure and enable Freefall controls in Accessibility settings. On recent Android versions, sideloaded apps may be subject to restricted settings. Only enable if you trust the source; Android may prevent enabling the service.
2. Open a target app. Tap Command or Voice on the floating panel. For voice, Android's speech provider supplies a transcript; edit it if necessary. The offline preference is advisory, not a guarantee. The app itself has no INTERNET permission.
3. Tap Review on floating panel, then confirm within 30 seconds. Screen-bound commands require the same package and window as when command entry opened. If the window changes, retry. Tap Cancel to discard or Stop to disable the service. Hide removes the overlay; open Freefall to show it again.
4. Use exact English commands: open Chrome, tap Search, type hello, scroll down, scroll up, back, home, inspect screen. Type replaces the focused field's contents, not append. Inspection shows up to six accessibility labels, not screenshots or OCR. No multi-step autonomous execution. For messaging, navigate manually, focus a text field and use type; review and send yourself.

## Privacy and limitations
No screenshot capture, remote backend, persistent screen history, cloud AI planner, or background action execution. Accessibility access is powerful: inspect source and disable when not using. Password fields and common sensitive button labels are blocked on a best-effort basis; this is not comprehensive sensitive-content detection. Do not use in banking, authentication or other high-risk apps. WebViews, games and custom UI may expose little accessibility information. Some OEMs may restrict overlays, speech or background activity launches. Commands are deterministic, not LLM-driven. Screen identity checking does not ensure every element is unchanged. Local speech provider may use the network. No app-store compliance or device testing claim.

## Tests
bash tests/run.sh checks the pure Java command parser. The GitHub workflow compiles and packages the Android app. Manual device acceptance remains required: enable/disable, voice availability, open an installed app, exact tap, focused text replacement, inspect, scroll, cancel, expiration, changed window rejection, hide/reopen, stop, and blocked sensitive labels. Test only in benign apps.

## Next iteration
Optional opt-in on-device or hosted multimodal planner with explicit per-request consent, redaction and structured action proposals. Pixel-based screen analysis would require separate permission and visible capture controls. No model integration or screenshot implementation is included in this release.
