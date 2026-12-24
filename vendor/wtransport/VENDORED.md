# Why this copy exists

This is [wtransport](https://github.com/BiagioFesta/wtransport) 0.7.2 by Biagio Festa, under MIT or Apache-2.0, without its examples.
Two numbers in `src/driver/mod.rs` differ: the queues for two-way streams hold 4 instead of 1. `Cargo.toml` also allows deprecated functions, so that builds stay quiet.

Each stream takes a place until its first bytes come. macOS opens stream 0 and never uses it, and gives apps no way to do so. With
one place, stream 0 kept it for ever, and the stream after it, which asks for the session, was never looked at.

`a_session_can_start_on_a_later_stream` in `src/server.rs` checks this. The copy can go when that passes with a released version.
