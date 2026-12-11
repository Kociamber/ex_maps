Application.put_env(:ex_maps, :legacy_base_url, "http://127.0.0.1:1")
Application.put_env(:ex_maps, :routes_base_url, "http://127.0.0.1:1")
Application.put_env(:ex_maps, :places_base_url, "http://127.0.0.1:1")
Application.put_env(:ex_maps, :api_key, "TEST_SECRET_KEY")

ExUnit.start(exclude: [:live])
