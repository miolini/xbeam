defmodule HelloWeb.Router do
  use Phoenix.Router

  get "/", HelloWeb.PageController, :index
  get "/hello/:name", HelloWeb.PageController, :hello
  get "/api/status", HelloWeb.PageController, :status
  get "/health", HelloWeb.PageController, :health
end
