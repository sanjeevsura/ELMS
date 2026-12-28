# ELMS phase 17: citizen-first operational experience

## Scope

Built on the verified phase 16 candidate, not the unrelated Antigravity branch
`feat/elms-master-upgrade`. Both branch histories are preserved. The latter
contains CONTROL and WEB implementations; those need a security-conscious
port to the validated backend, not a blind merge. It currently uses a query
token and fallback coordinates in its browser participation path, which must
not be carried into live use. Nothing is merged into main or deployed.

## User journeys and validation

| Scenario | Expected outcome / evidence |
|---|---|
| Ambulance, fire engine, police unit | An assigned authenticated ID fixes the category; mismatched category rejected. Private indoor demo permits exercising all three types. |
| Road user ahead, behind, cross-street | Research engine keeps baseline directional filtering; public advisory describes approximate source and asks for safe yielding. No implied verified clear lane. |
| Citizen / passenger | Separate opt-in session receives general awareness only when ahead of predicted path, within bounded path vicinity; never counted as an obstruction. |
| Multiple missions | One conservative warning, no specific source direction or lane instruction. |
| Stale GPS, stale alert, lost connection, opt-out | Fail closed; cancel advisory speech and notifications. Retain historical record only. |
| Connected phone audio | Android navigation speech requests transient audio focus; denied focus suppresses speech, granted focus follows the OS-selected route. Parked audio preview for three categories and English, Telugu, Tamil, Hindi. |
| Bluetooth, motorcycle, car, Meta glasses | Compatible Bluetooth audio output can be used when selected by Android. Dedicated car display / Meta SDK and headset speech, actual language pronunciation, vibration and background reliability require physical tests. Full Android Auto UI is a separate allowed-category review, not implied by generic Bluetooth. |
| Offline facilities | Real OSM snapshot 2026-12-27 — hospitals, emergency-tagged hospitals, police and fire stations in South India. Straight-line approximate map points only; availability, emergency capability and entrances must be confirmed externally. |
| Browser participation / authority controls | Present on Antigravity branch only. Reconcile safely after core mobile review. No unknown-device broadcast; foreground browser GPS only. |
| Actual Android and real local database verification | CI starts disposable local backend, tests all three driver alert types and multi-emergency handling, operator mission activation/termination plus offline place searches. Tests use synthetic demo positions, no real road activity. |

## Remaining release gates

Reachable HTTPS/WSS server and isolated test MongoDB; Firebase project
configuration; production key signing; physical Android tests with GPS,
screen-off/force-stop, network changes, audio focus, Bluetooth and Meta audio
paths; human-language and accessibility validation; controlled field test with
authorized emergency services. Passing simulator or automated tests is not a
safety certification. The apps may not be used for real emergency road
guidance until these gates are completed.

## References

- Geofabrik India Southern Zone dataset: https://download.geofabrik.de/asia/india/southern-zone.html
- OpenStreetMap emergency-capable hospital tagging: https://wiki.openstreetmap.org/wiki/Tag:emergency%3Dyes
- Android audio focus: https://developer.android.com/media/optimize/audio-focus
- Android for Cars: https://developer.android.com/training/cars/platforms/android-auto
- Meta Wearables Device Access Toolkit: https://developers.meta.com/wearables/device-access-toolkit/
