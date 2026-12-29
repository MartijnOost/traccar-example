# traccar-example

A made-up courier company on real software. The software is [Traccar](https://www.traccar.org) (open source, Apache 2.0), which follows vehicles. The company, the people, the vehicles and the trips are invented. It is not a client and not a client's result.

It plays the part of "the client's system" next to Harbour: a second, entirely different system for the agents of [harbour-pilot](https://github.com/MartijnOost/harbour-pilot) to explore. Traccar's own code is not in here; the official version is used as it is.

## Where it runs

https://traccar.transformaitive.com, with Traccar's own sign-in in front. What the server did last: https://traccar.transformaitive.com/_status.txt

## Start it on Google Cloud

In [Cloud Shell](https://shell.cloud.google.com), with your project chosen:

```
git clone --depth 1 https://github.com/MartijnOost/traccar-example && cd traccar-example && bash google.sh start
```

Then point the web address to the address it prints. `bash google.sh` without a word after it lists the rest, also how to take everything away.

## Visitors

`visitor@example.com` may only look: one login for all visitors, given to who asks for it. `bash google.sh visitor` shows it, `bash google.sh visitor new` replaces it.

A look-only login in Traccar can still change its own password, which would lock out every other visitor, and share a vehicle with anybody who has the link. So the web address (`Caddyfile`) stops everything from this login that is not reading. After every change here the server tries that itself, and the status page says what came out.

### An account of their own

A visitor who asks on the sandbox page gets a mail with a link that works once, for one day. It opens `/welcome` here (`door.py`, `welcome.html`), where they choose a password. The account has their own mail address, can only look, and is removed after 30 days; a new link gives a new password. `door.py` asks the mail service of transformaitive.com whose link it is (`/s/sandbox/whose`) and tells it when it was used. No address or password is in this repository, on the status page or in a log.

The web address knows a visitor by a calendar in Traccar that only visitors have (`MARK` in `fleet.py`). An account gets it before anybody knows its password.

## The files

| File | What |
|---|---|
| `google.sh` | Makes, opens and removes one small server in Belgium |
| `.github/workflows/server.yml` | Gives the server a new `server.sh`, restarts it or renews the visitors' login, without a password or key |
| `after.sh` | Looks whether the server is well after that |
| `server.sh` | Google runs it at every start of the server. It sets up the minute-by-minute look at this repository |
| `update.sh` | What the server does every minute: takes what is new here, keeps Traccar and the web address running, drives the vehicles |
| `fleet.py` | Makes the company once, and drives its vehicles |
| `traccar.xml` | Traccar's settings. No position is sent to an outside service for street names |
| `Caddyfile` | The secure web address |

- From the internet only the web address is open. The machine itself is reached only by somebody signed in to the Google project.
- The logins are made on the server and are never in this repository. Nobody can sign up.
- A link to a vehicle that somebody shares in Traccar works without a sign-in. That is how Traccar is made, and one of the things to find out about it.
