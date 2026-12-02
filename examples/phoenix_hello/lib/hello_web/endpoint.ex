defmodule HelloWeb.Endpoint do
  use Phoenix.Endpoint,
    router: HelloWeb.Router,
    supervisor: HelloWeb.Supervisor,
    on_request: {HelloWeb.StatsServer, :record_request, []},
    port: 4000
end
