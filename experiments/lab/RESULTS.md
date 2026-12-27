# Scheduling experiments: results

25 December 2026. Simulator: iPhone 17 Pro Max, iOS 26, on GitHub. **Nothing here has been checked on an iPhone yet.**
Runs: [first](https://github.com/Krowsingre/mnesa/actions/runs/51797448352), [second](https://github.com/Krowsingre/mnesa/actions/runs/51802576368), [third](https://github.com/Krowsingre/mnesa/actions/runs/51822310608).

## 1. Combining the scheduling methods (computer trial, `Engine/hybrid.py`)

| Question | Result |
| --- | --- |
| Do the chosen requests go off exactly when asked? | Yes, in all 578 schedules tried, including both clock changes |
| Does changing one reminder harm another? | No, in 150 simulated months (18,000 changes, 2.3 million alerts, never more than 63 waiting) |
| Random single reminders that run with no help | 78%, against 39% under the unreleased 0.3 rules |
| Random reminders that all fit together (each fits alone) | 2: 99%, 3: 93%, 5: 80%, 8: 55% |
| Down time after a clock change, Mnesa closed for a week | GMT requests: 7 alerts in down time. Local clock requests: 0 |

The percentages depend on the mix of reminders I made up. They compare rules and do not predict real use.

**Extended reminders** (too long to set in full) get topped up. What they keep for themselves is a trade-off:

| Room kept by the extended reminder | Later reminders refused | Every 7 minutes, untouched, no down time |
| --- | --- | --- |
| All 63 | 100% | 7.3 hours |
| 32 (half) | 11% | 3.7 hours |

Every 7 minutes with nights off for 30 days, by how many alerts get answered or cleared while awake. Share of months with at least one gap:

| Answered | 63 places | 32 places |
| --- | --- | --- |
| 1 in 10 | 42% | 100% |
| 1 in 5 | 0% | 50% |

Still not possible without help: an uneven interval resumed partway through, and 7 or 10 minutes with nights off and no end.

## 2. Notification actions

| Case | Result |
| --- | --- |
| Done, app in the background | **Works.** iOS ran the app and it went from 39 back to 40 waiting alerts |
| Done, app closed | **Partly shown.** After Done, iOS started the app without anyone opening it, but the app had not received the tap when the test ended about 37 seconds later. An earlier run was also inconclusive |
| Clearing an alert | **Not shown.** The test never managed to clear the alerts, so it says nothing about iOS |

Because iOS does start a closed app, Mnesa should top up whenever it starts, not only when it receives the tap. That is not tested yet.

## 3. Calendar

| Question | Result |
| --- | --- |
| Hourly for a year, 7 AM to 10 PM, as 16 daily series | **Held in full:** 5,840 of 5,840 events, the last on the final day |
| Does an alert appear? | **Yes, 8 of 8** in the [third run](https://github.com/Krowsingre/mnesa/actions/runs/51822310608), each in the right minute: five daily series, then three alerts of one event |
| One event with many alerts | It saved and read back 960 alerts, and three alerts of one event all appeared |

The second run saw only one of three series and none of the many-alert event. Two faults in the test explain it:

- **A banner that stays hides the next one.** Calendar banners stay until swiped away. The third run swipes each one away. This explains the alerts of the last event.
- **The store was overloaded.** The second run had just saved events with up to 960 alerts a day and failed to delete them. When an alert is due, Calendar wakes and searches for alerts in the next 31 seconds. With so many, that search was probably too late for the first two. This is likely, not proven, and it is a warning against putting very many alerts in Calendar.

What a Calendar alert looks like: it comes from Calendar rather than Mnesa, is marked Time Sensitive, stayed on screen for over 4 minutes until the test ended, and shows the event's time.

## 4. Requests that end by themselves (27 December 2026, simulator with iOS 26)

A repeating clock request that names a week of a year fires only inside that week.

| Question | Result |
| --- | --- |
| Every minute, in a week that ended at 23:42 | **Stopped exactly.** Alerts at 23:38, 23:39, 23:40 and 23:41, then none ([run](https://github.com/Krowsingre/mnesa/actions/runs/52023746075)) |
| Every minute, in the week that began at 23:42 | **Started exactly.** 23:42, 23:43 and so on |
| Can a week start on any weekday? | **Yes**, if the request brings its own calendar. The phone's region was set to start weeks on Monday |
| Once a day for a week, across New Year | The simulator's calendar lists all 7 days and none after. Real delivery over 7 days was not watched |
| A year and a month instead of a week | Fires once |
| After changing the time zone (New York or GMT to Tokyo) | A request **without** its own calendar arrived on Tokyo time. One **with** its own calendar stayed on the old time ([run](https://github.com/Krowsingre/mnesa/actions/runs/52024182005)) |
| After its last alert | iOS can go on listing the request, so Mnesa removes it |

Not checked on an iPhone.
