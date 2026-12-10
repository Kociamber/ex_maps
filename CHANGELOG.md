# Changelog

## Unreleased
    - Added simple tests
    - Added an offline test harness: Bypass-based `ExMaps.FakeGoogle` helpers and a smoke test.
      Tests that call Google are tagged `:live`, live in `test/live/` and are excluded by default
    - Added the `:legacy_base_url` config key (testing/proxy aid); when unset the Google host is used as before
    - Replaced Travis CI with GitHub Actions (Elixir 1.17 / OTP 27 and Elixir 1.20 / OTP 29)
    - Stopped tracking the Dialyzer PLT (`priv/plts`); it is now built in `_build/plts`
    - Updated credo, dialyxir and ex_doc; removed unused entries from `mix.lock`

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
