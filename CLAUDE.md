# Working on traccar-example

- This repository is public: no password, no key, no person's address.
- Everything about the company is made up and says so. It is never shown as a client.
- `server.sh` runs at every start of the server, so running it twice must change nothing the second time.
- The Traccar version is fixed in `server.sh`. A new version also needs a new contract file in harbour-pilot (`ati/examples/traccar/contract.json`), made with `ati/system-contract.mjs`.
- Nothing changes a running server from here: it keeps the files it was started with.
- Martijn merges.
