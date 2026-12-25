# Scheduling experiments: results

25 December 2026. Simulator: iPhone 17 Pro Max, iOS 26, on GitHub. **Nothing here has been checked on an iPhone yet.**
Runs: [first](https://github.com/Krowsingre/mnesa/actions/runs/51797448352), [second](https://github.com/Krowsingre/mnesa/actions/runs/51802576368).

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
| Does an alert appear? | One of three test series was seen, in the right minute. **The first two, due 2 minutes and 1 minute earlier, were not seen although the test was already watching.** The cause is unknown, so Calendar can't be called reliable |
| One event with many alerts | It saved and read back 960 alerts. None of its three test alerts was seen, but another banner was covering the screen, so delivery is **unknown** |

What a Calendar alert looks like: it comes from Calendar rather than Mnesa, is marked Time Sensitive, stayed on screen for over 4 minutes until the test ended, and shows the event's time.
