# traccar-example

A made-up courier company on real software. The software is [Traccar](https://www.traccar.org) (open source, Apache 2.0), which follows vehicles. The company, the people, the vehicles and the trips are invented. It is not a client and not a client's result.

It plays the part of "the client's system" next to Harbour: a second, entirely different system for the agents of [harbour-pilot](https://github.com/MartijnOost/harbour-pilot) to explore. Traccar's own code is not in here; the official version is used as it is.

## Start it on Google Cloud

In [Cloud Shell](https://shell.cloud.google.com), with your project chosen:

```
git clone --depth 1 https://github.com/MartijnOost/traccar-example && cd traccar-example && bash google.sh start
```

Then `bash google.sh ready`, `logins`, `open`, and `remove` to take everything away.

| File | What |
|---|---|
| `google.sh` | Makes, opens and removes one small server in Belgium |
| `server.sh` | Runs on that server at every start. Installs once, then only checks |
| `fleet.py` | Makes the company once, and drives its vehicles every minute |
| `traccar.xml` | Traccar's settings. No position is sent to an outside service for street names |

- The server has no open door to the internet. Only somebody signed in to the Google project gets to it.
- The logins are made on the server and are never in this repository.
