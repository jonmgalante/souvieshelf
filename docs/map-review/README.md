# Souvenir Map review

Open **Map** from Our Library to turn the globe. Drag or pinch the map, use the zoom buttons, or tap the globe control to return to the opening view. A photo pin opens a preview with the acquisition place. A shared pin opens a chooser. Select a souvenir, open its preview, then go back to the same selection and camera. **Places** also reaches pins on the far side of the earth.

From **Library → Trips → Amalfi Coast → View on Map**, the map starts over Ravello. From **Library → Places → Ravello → View on Map**, it starts over the saved place. Both scoped maps stay still. On the full-library globe, VoiceOver, Reduce Motion, selection and leaving the map suspend automatic rotation.

## Simulator captures

[Play the globe walkthrough](globe-walkthrough.mp4). It shows a finger turn toward Japan, the Ravello photo chooser, the ceramic octopus and the return to its preview.

| View | Captures |
| --- | --- |
| Library and Map | [Light](library-map-light.jpg) · [Dark](library-map-dark.jpg) |
| Globe, trip and groups | [Turning toward Japan](globe-turn.jpg) · [Amalfi preview and Kyoto chooser](trip-and-group.jpg) · [Six items becoming five](five-and-six.jpg) |
| Display sizes | [Accessibility Extra Large and full-width iPad](accessibility-width.jpg) |
| Basemaps | [Released web and native iPhone](basemaps.jpg) |

The generic simulator build and all 75 project tests passed. The iPhone 17 simulator on iOS 26.1 opened all eight grouped objects by UUID and returned to the same preview. The Kyoto map updated to five after soft deletion and back to six following restoration in Recently Deleted. The Quito fallback, country-only Peru, place navigation, pinching, zoom controls and the camera after Back were exercised in the running app. Tests also cover the prime meridian, date line, far hemisphere, a single-town library and motion suppression.

The wide check used an 820-point iPad Air 11-inch (M3) simulator with a test-only universal build. The distribution target is iPhone. Physical-device testing remains open. All records and object photos in these captures are synthetic. The review apps used local Core Data with CloudKit mirroring disabled.

## Replay with synthetic souvenirs

Build a separate Debug simulator app with a fresh bundle identifier and the Swift compilation condition `SOUVIESHELF_LOCAL_REHEARSAL`. This condition disables CloudKit mirroring for that simulator app. The map reads its active Core Data library, including country-only souvenirs. Basemap imagery is supplied by Apple Maps.

Generate the local fixture on macOS using the compiled app's data model. Pass an empty output directory. The generator writes a new package and refuses to overwrite an existing package.

```sh
swift SouvieShelfTests/Fixtures/Gallery/make-fixture.swift \
  /path/to/Debug-iphonesimulator/SouvieShelf.app /path/to/review-output map
```

Install the separate build on a test simulator. Before its first launch, copy the new package’s `AppData/Library/Application Support/SouvieShelf` directory into the same relative location in its app data container. Then open the app.

| Saved acquisition place | On the shelf | Eligible for pins | Expected display |
| --- | ---: | ---: | --- |
| Ravello, Italy | 2 | 2 | Primary photo with a two-item chooser |
| Kyoto, Japan | 6 | 6 | Numbered circle with all six souvenirs |
| Quito, Ecuador | 1 | 1 | Cobalt fallback on the equator |
| Lima, Peru | 1 | 0 | Country counted and souvenir available in Library |
| **Total** | **10** | **9** | **4 countries** |

Open each of the two Ravello and six Kyoto souvenirs and return to its preview. In the Kyoto trip map, soft-delete **Carved figure** from its detail. The same map should now show a photo with a count of five. Restore the object in **Library settings → Recently Deleted** to return the group to six.

## Basemap choice

The shipped web component uses Mapbox Light v11. It was rendered with the same synthetic acquisition locations for comparison with the native realistic hybrid globe. Apple supplies satellite imagery and nighttime lighting. The web style uses pale vector land and boundaries. [Released component](https://github.com/jonmgalante/souvenir-shelf/blob/4ed2096aa90a088d2cb95df537c722948beef934/src/components/map/MapView.tsx)

The draft uses MapKit. A native Mapbox alternative would load a vector style with globe projection through the Maps SDK for iOS. Light v11 is available as a legacy style and is no longer maintained. Mapbox recommends Standard for new designs. [iOS globe projection](https://docs.mapbox.com/ios/maps/guides/projections/) · [Light style status](https://docs.mapbox.com/map-styles/reference/light/)

On November 30, 2026 the published mobile rate was free through 25,000 monthly active users, then $4 per 1,000 for the next 100,000. Integration requires a Mapbox access token. An app using this basemap must display the wordmark and attribution and give users a telemetry opt-out. [Mobile pricing](https://www.mapbox.com/pricing) · [iOS billing](https://docs.mapbox.com/ios/maps/guides/pricing/) · [iOS attribution](https://docs.mapbox.com/help/dive-deeper/attribution/) · [Terms](https://www.mapbox.com/legal/tos)
