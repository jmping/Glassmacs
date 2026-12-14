# Protocol evidence journal (experimental)

This bounded SQLite WAL journal is a local, non-network model for the *durable request-ID and command-outcome layer*, not an R execution host. It never runs source. It commits UUID, entire validated source envelope, current state, and event record before sending acknowledgement. Duplicate request with changed bytes fails; identical retry returns existing state, even after restart. An uncertain outcome is never re-enqueued or rerun.

On reopening a journal, the caller must invoke `reconcile_restart()` before authorizing new submissions: any nonterminal command is classified as **uncertain**. SQLite synchronous=FULL is requested, but machine power-loss and storage corruption are not independently proven safe; a full production host needs filesystem protection, backups/recovery and a process ownership model.

It is intentionally a **single-owner prototype**: no authorization, encryption at rest, user partitioning, session process handle, R evaluation, cross-device concurrency control, output streaming, or audit retention policy is implemented. Source text is stored in the SQLite payload; treat the journal as sensitive research data, restrict host filesystem permissions, and do not enable it for actual research sources or serve over SSH in this stage.

The journal deliberately does not prune completed request IDs. When full, it refuses further submissions rather than forgetting an ID that could later be retried and executed a second time. A future production retention/compaction protocol needs scoped deduplication epochs, retirement acknowledgements and explicit irrecoverability controls.
