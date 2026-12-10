# Changelog

## Unreleased
    - Added simple tests
    - Added an offline test harness: Bypass-based `ExMaps.FakeGoogle` helpers and a smoke test.
      Tests that call Google are tagged `:live`, live in `test/live/` and are excluded by default
    - Added the `:legacy_base_url` config key (testing/proxy aid); when unset the Google host is used as before
    - Replaced Travis CI with GitHub Actions (Elixir 1.17 / OTP 27 and Elixir 1.20 / OTP 29)
    - Stopped tracking the Dialyzer PLT (`priv/plts`); it is now built in `_build/plts`
    - Updated credo, dialyxir and ex_doc; removed unused entries from `mix.lock`
    - Stopped starting `:wx`, `:observer` and `:runtime_tools`; headless releases now boot.
      Hosts that use them must add them to their own `extra_applications`
    - Removed the unused `shards` dependency (and the `n_shards` cache option from `config/config.exs`)
    - Requires Elixir `~> 1.17`; stay on 1.1.3 for Elixir 1.12-1.16
    - The Hex package ships only `lib`, `mix.exs`, `.formatter.exs`, README, LICENSE and CHANGELOG
      (no Dialyzer PLT) and has the correct description; the CHANGELOG is back in the docs

### 1.0.0 - 30-08-2018
### Added
    - Basic ExDoc configuration
    - Markdown documentation (README, LICENSE, CHANGELOG)

### 1.1.0 - 08-08-2018
### Added
    - Distance Matrix interface and the tests
### Modified
    - Architectural overhaul:
      Each interface type (calculate directions, distance matrix) has now own
      supervised GenServer process. This process is responsible for spawning child
      worker tasks for API calls / caching purposes. It allows to reduce queuing
      for multi interfaces calls.
    - Re-factored and prettified code ;)
