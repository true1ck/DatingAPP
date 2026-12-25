# Drop night

The weekly introductions. Times below are India time with the settings as they come: the send is
Thursday 20:00 (`drop_weekday` and `drop_time` on `/admin/config`), and everything else moves with
it. A reviewer is needed on Thursday before 19:30, and someone who can reach the server until 20:30.

| When | What happens by itself | What a person does |
| --- | --- | --- |
| Monday to Wednesday | nothing | Empty the profile review and identity queues, so that new members are in. Check `/admin/venues` has times for the next week. |
| Wednesday 23:00 | the matching run starts, and is retried hourly until the cut-off | nothing |
| Wednesday 23:30 on | alert if there is no run (`match_run_missing`) | see below |
| Thursday | | Review every pair under `/admin/matches`: approve, hold or swap, and fix notes. |
| Thursday 19:00 | alert if pairs are still unreviewed | finish them |
| Thursday 19:30 | pairs not reviewed are **held**, not sent | |
| Thursday 20:00 | approved pairs are sent; members are told | Watch the alerts. |
| Thursday 20:10 on | alert if the send did not happen | **Send approved now** on the matching page |
| Friday | | Read support messages and reports from the night. |

## The night before: five minutes

- `sudo mila doctor` has no `FAIL`.
- The MSG91 balance covers a text to everyone without the phone app.
- The disk has room, and the last backup is under three hours old.
- No update is planned for Thursday.

## When an alert comes

| Alert | What to do |
| --- | --- |
| `match_run_missing`, `drop_run_missing` | press **Run this week's matching** on `/admin/matches`. If nothing starts, `sudo mila logs engine` and `sudo mila status` |
| `match_run_failed` | `sudo mila logs engine`; if it ran out of memory, raise `ENGINE_MEM_LIMIT` ([production.md](production.md), section 5) and run it again |
| `match_run_slow` | an hour is too long: check memory (`free -h`) and the engine's log; a stopped run is marked failed by itself |
| `drop_unreviewed` | review now; after 19:30 approve what should go and press **Send approved now** |
| `drop_not_sent` | **Send approved now**. If that fails, `sudo mila logs functions` and `sudo mila logs db` |

A run that proposes no pair says why on the matching page. Introduce by hand the members who have
waited longest.

A pair approved after the cut-off is not sent by itself: use **Send approved now**.

## If something is wrong with the pairs

Before 20:00, **hold** the pairs on the matching page: a held pair is not sent. Holding is one pair
at a time, so decide early. Once sent, an introduction can't be taken back; a member who should not
have been introduced to someone can be helped by suspending the other (safety) or by a message.
