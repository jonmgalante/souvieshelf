# Test a private SouvieShelf build on two phones

Use two iPhones with separate iCloud accounts, a disposable collection, and the same TestFlight build. Record each phone’s model, iOS version, build number, and what appeared on each screen. Use synthetic photos and stories.

## Confirm the build

1. In Apple Developer, open the existing App ID `com.souvieshelf.app`. Check its team, the associated CloudKit container, and Push Notifications. Set the app target’s `SOUVIESHELF_CLOUDKIT_CONTAINER` to that exact identifier. It supplies both the entitlements and the Core Data configuration.
2. Exercise the model with test records in CloudKit development. Compare the record types, fields and indexes with the intended production schema. An offline model check or simulator test cannot establish the state of either environment.
3. Check the archived and distribution-signed app’s bundle ID, version, build, team, CloudKit container, CloudKit service and push entitlement. For the App Store export confirm the production environment, then upload to the existing App Store Connect record. Verify the build number and its two intended testers in TestFlight.
4. On one test phone, install the beta over the released 1.0.0 app using the existing bundle ID. On the other, start with a clean installation. Record whether the old app’s local data survives and which shelf opens. On this candidate, a retained web app sandbox does not import a legacy collection into Our Library. The native minimum is iOS and iPadOS 17. The previous release supported version 13.

## Create and join Our Library

1. On the owner phone, choose **Create Library**. Create a test trip and add a sample souvenir with a recognizable photo, a story, and a **Got it in** place. Assign it to the trip.
2. Open Library settings and tap **Invite Partner**. Use Apple’s sharing sheet to invite the other account. On the partner phone, close SouvieShelf, open the invite, and accept it. Record whether the app opens from the link and what appears while the library is arriving.
3. Verify that the partner sees the same souvenir, photo and trip without creating a second library. In Settings inspect the owner and participant status on their respective phones.

## Add, edit, and restore after sharing

1. Disconnect the owner phone. Add a second test souvenir with a photo, place and trip. Quit and reopen the app while offline. Open the saved item and its photo again. Reconnect and check the same fields and photo on the partner phone.
2. On the partner phone add a third test souvenir with a different photo. Verify it arrives on the owner phone. Edit the owner’s sample story from the partner phone and compare both screens after sync.
3. Soft-delete the designated sample. Check Library, its place, its map pin, its trip and Recently Deleted on both phones. Restore it and verify the photo and story on both devices.
4. Soft-delete the designated trip and verify its souvenirs remain in Library. Restore the trip in Recently Deleted and check the resulting trip membership and both screens.
5. Keep the legacy service inaccessible to the app throughout this run. With the device offline save and reopen another test souvenir, then reconnect and verify the partner’s view. Leave the legacy service configuration as it was.
6. On iPad, open the Gallery at regular width, narrow the app window, and navigate to Map. Record the observed window widths and whether the controls remain reachable.

Record invitation acceptance, each direction of sync, local availability during a delay, and the outcome after reconnecting. Keep signed exports, invitation links, account details, and device screenshots containing personal information private.
