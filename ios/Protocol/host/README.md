# Offline stdio host spike

Run `python3 ios/Protocol/host/agent_stdio.py` with one JSON object per input line. The process responds with one bounded JSON object per input line. Supported: a v0 handshake and an **offline test session listing**. All submit frames fail closed. The process does **not** use R, ESS, SSH, SFTP or the network. It has no authentication and MUST NOT be published as a host service or opened to remote clients.

An authenticated transport and host permission boundary are prerequisites for any future execution enablement. In particular, SSH login alone should not implicitly grant arbitrary file roots, source uploads, R processes or command replay. Run tests via `python3 -m unittest discover -s ios/Protocol/host -p 'test_*.py' -v`.

**Durability**: this spike is memory-only. Every process restart loses session history and request deduplication. A future production agent must persist request identifiers and uncertain execution outcomes prior to submission, retain a bounded output cursor, establish process incarnation identity, and never silently reissue ambiguous commands.
