# Install Coursive on an iPad

Open the successful **iPadOS IPA** run for the desired commit in GitHub Actions. Download the **Coursive-iPadOS-unsigned** artifact and extract its outer ZIP to obtain Coursive-iPadOS-unsigned.ipa. The packaged assistant requires iPadOS 17 or later for WebKit scheduling. Installation requires an Apple development signature and a provisioning profile covering the device.

## Install the downloaded IPA

1. Connect the iPad to the computer, unlock it and trust the computer. Enable Developer Mode in Settings if the device requests it.
2. In Sideloadly, select the connected iPad and the downloaded IPA, choose the Apple ID used for development and start signing. Alternatively, install AltStore Classic on the iPad using AltServer, transfer the IPA to Files, then select it from the add button under **My Apps**.
3. If prompted, trust the developer identity in **Settings → General → VPN & Device Management**. Open Coursive. The local library appears in **Files → On My iPad → Coursive** after the first launch.
4. Renew the signature before its provisioning profile expires. Use the same signing identity and application identifier when updating to preserve the installed sandbox.

## Install with Xcode and an Apple ID

On a development Mac with Xcode, Flutter and CocoaPods, check out the exact commit from the build. Run `npm ci --prefix agent`, `npm --prefix agent run bundle:ios -- ../app/ios/Runner/CoursiveHost`, and `bash scripts/ios/build-daemon.sh` from the repository root. In the app directory, run `flutter pub get` and `flutter build ios --config-only --release --no-codesign`. Install the pods from app/ios with `pod install`, then open Runner.xcworkspace.

Add your Apple ID to Xcode, select the Runner target and enable **Automatically manage signing** under **Signing & Capabilities**. Choose your team and a bundle identifier it can provision. Connect the iPad, select it as the run destination and use **Product → Run**. Xcode signs and installs Runner. Subsequent launches use the daemon in the app.

## Open a shared library

In the synchronization settings, choose a folder in iCloud Drive or configure the existing WebDAV exchange. Keep the selected exchange separate from the working library in Files. If Files revokes the folder grant, select the folder again.
