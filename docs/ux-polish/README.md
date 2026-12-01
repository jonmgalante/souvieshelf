# Two trips through Our Library

The UX 1 audit found two places where the next tap misrepresented the shelf. An existing trip could get a “Trip added” receipt, and a trip with only travel photos opened an empty map. These comparisons use the audited build at [a221297](https://github.com/jonmgalante/souvieshelf/commit/a221297de3ff73152b781ef5cf86d3190c0786b6) and the app in this branch.

## Review an existing trip

Open Library → Trips → Find my past trips. Choose the 2013 Naples & Ravello visit, keep the existing trip, and select the coast and lemon plate from its five private candidates. Both photos are already on the shared shelf. The old confirmation showed a number. Seeing the images again took one tap into the chooser and one tap back. The revised confirmation shows both thumbnails, the existing trip details, and “Already in Our Library” on the same screen.

![The Gallery and both versions of the sharing review in light mode](sharing-light.jpg)

![The Gallery and both versions of the sharing review in dark mode](sharing-dark.jpg)

The 2021 Ravello visit starts with zero shared photos. From that trip, “Find photos on this iPhone” lets the partner contribute two of their own. The confirmation names Ravello and the number of new photos. Repeating the same selection keeps one copy of each.

| Action on the existing shelf | Trips after approval | Shared travel photos after approval |
| --- | ---: | ---: |
| Start with Kyoto, Naples & Ravello, and Ravello | 3 | 2 |
| Review Ravello with no photos selected | 3 | 2 |
| Re-select the two existing Naples & Ravello photos | 3 | 2 |
| Add two new photos to Ravello | 3 | 4 |
| Select those two Ravello photos again | 3 | 4 |

This rehearsal creates zero souvenirs. The partner-facing content is the saved trip details and approved travel photos. Unselected images, the private timeline, and Photos identifiers stay on the originating iPhone.

![The same Ravello trip with zero, two new, then two repeat selections](ravello-replay.jpg)

![The old receipt and the two revised results for existing trips](receipts.jpg)

## Add the first souvenir from a trip

Open Library → Trips → Naples & Ravello on a fresh copy of the partner shelf. The trip has two approved travel photos and zero souvenirs. The audit found a suitcase, a map with zero pins, and a return to Library to start Add. The revised trip uses the coast photo for its cover and opens the one-photo capture sheet in one tap with the trip already selected. Cancel returns to the trip.

![The Gallery and both versions of the empty trip in light mode](trip-light.jpg)

![The Gallery and both versions of the empty trip in dark mode](trip-dark.jpg)

Choose the photo of the ceramic octopus taken at home in New York. Save without typing and go Back. The trip now contains one souvenir, which opens directly. The acquisition date and place are empty. Edit “Got it in” to Ravello, Italy. The trip then offers a map with one pin. Opening that pin returns to the same object.

![The one-photo editor, the trip after saving, and the selected Ravello pin](souvenir-flow.jpg)

## How to repeat the comparison

Use an iPhone 17 simulator on iOS 26.1 (23B86), 402 × 874 points. Use local rehearsal stores and the synthetic Photos history from [the discovery walkthrough](../past-trip-discovery/README.md). The discovery phone has 79 images across multiple years. Each task starts from a separate copy of the three-trip participant fixture. The Gallery reference in each comparison uses the audit’s returning ten-souvenir shelf. Images show the running app.

The light-mode before images come from UX 1. The dark-mode before images were captured by running the same baseline again. At Accessibility Extra Large, the Gallery’s Souvenirs menu opened Trips, the trip’s Add action was reachable, and the two-photo review scrolled above its visible confirmation button.

![Trip and sharing review at Accessibility Extra Large](large-text.jpg)

All 85 app unit tests passed. The suite covers both Core Data store scopes, edited trips, photo order, duplicate content with different IDs, retries, changes between review and save, and one-photo capture with the starting trip. The on-device follow-up is to retrieve a selected original from iCloud Photos and check delivery in both directions between two Apple accounts, including after reconnecting.
