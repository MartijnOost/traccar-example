# Working on traccar-example

- This repository is public: no password, no key, no person's address.
- Everything about the company is made up and says so. It is never shown as a client.
- **A merge to `main` is live within a minute:** the server runs `update.sh` from here as root. Read a change with that in mind.
- `update.sh` runs every minute, so running it again must change nothing. It is tried on a local copy first, also going from the version that runs now. Let the copy take the new version by itself (from a local `origin`): the minute that takes it still runs the old `update.sh`, with the new other files (29 December 2026: the visitors' login was skipped that way).
- After a merge, read https://traccar.transformaitive.com/_status.txt until it says READY with the new version.
- The status page is for anyone: no login, password or name in it.
- `/_explorer.txt` holds the planner's, driver's and customer's login for the explorer of Harbour, locked with Harbour's public key. The owner's login never goes in it.
- `visitor@example.com` is one login for all visitors, given out by Martijn and never put on a page. The Caddyfile stops what it sends that is not reading, because Traccar lets a look-only login change its own password and share a vehicle. It knows every visitor by one calendar that only they have (`fleet.py visitor` prints its number). The status page must say "can change nothing" after a merge.
- `door.py` and `welcome.html` (the page where a visitor chooses a password) are the same in lender-example, apart from a few words in `welcome.html`: change both. A visitor's account gets the calendar `MARK` before its password is known, because the Caddyfile knows visitors by it. No mail address in a log, on the status page or in this repository.
- `/_visitor.txt` hands that login to the mail service (Martijn, 29 December 2026: visitors get it by mail at once), locked with the service's public key in `visitor-key.pem`. The private key stays on AWS. The file is there only while the login has been tried and holds. A new key is a change of that file.
- The Traccar version is fixed in `update.sh`. A new version also needs a new contract file in harbour-pilot (`ati/examples/traccar/contract.json`), made with `ati/system-contract.mjs`.
- The job `Server` (`.github/workflows/server.yml`) does what somebody would otherwise type in Cloud Shell: `ready`, `update`, `restart`, `renew` (a new login for visitors). Start it with `gh api -X POST repos/MartijnOost/traccar-example/actions/workflows/server.yml/dispatches -f ref=main -f 'inputs[what]=ready'`. A merge that changes `server.sh` starts `update` by itself. Never give Martijn a command to paste (29 December 2026).
- That job holds no password: Google knows it by GitHub's statement (`google.sh access`). Its log is for anyone, so it never does `logins` or `visitor`. Making or removing the server is not in it: that costs money or removes data, waits for Martijn's yes, and is then done in his browser.
- When the server was made anew, `google.sh access` has to be run again: its rights are on that one machine.
- Claude merges its own pull requests here, once the change has been tried on a local copy (Martijn, 27 December 2026). Anything that costs money, opens the server further or removes data still waits for his yes.
