defmodule MensaplanWeb do
  @moduledoc """
  The entrypoint for defining your web interface, such
  as controllers, components, channels, and so on.

  This can be used in your application as:

      use MensaplanWeb, :controller
      use MensaplanWeb, :html

  The definitions below will be executed for every controller,
  component, etc, so keep them short and clean, focused
  on imports, uses and aliases.

  Do NOT define functions inside the quoted expressions
  below. Instead, define additional modules and import
  those modules here.
  """

  def static_paths, do: ~w(assets fonts images favicon.ico robots.txt)

  def router do
    quote do
      use Phoenix.Router, helpers: false

      # Import common connection and controller functions to use in pipelines
      import Plug.Conn
      import Phoenix.Controller
      import Phoenix.LiveView.Router
    end
  end

  def channel do
    quote do
      use Phoenix.Channel
    end
  end

  def controller do
    quote do
      use Phoenix.Controller,
        formats: [:html, :json],
        layouts: [html: MensaplanWeb.Layouts]

      import Plug.Conn
      use Gettext, backend: MensaplanWeb.Gettext

      unquote(verified_routes())
    end
  end

  def live_view do
    quote do
      use Phoenix.LiveView,
        layout: {MensaplanWeb.Layouts, :app}

      import Phoenix.LiveView, except: [put_flash: 3]
      import MensaplanWeb, only: [put_flash: 3]

      unquote(html_helpers())
    end
  end

  def live_component do
    quote do
      use Phoenix.LiveComponent

      import Phoenix.LiveView, except: [put_flash: 3]
      import MensaplanWeb, only: [put_flash: 3]

      unquote(html_helpers())
    end
  end

  def html do
    quote do
      use Phoenix.Component

      # Import convenience functions from controllers
      import Phoenix.Controller,
        only: [get_csrf_token: 0, view_module: 1, view_template: 1]

      # Include general helpers for rendering HTML
      unquote(html_helpers())
    end
  end

  defp html_helpers do
    quote do
      # HTML escaping functionality
      import Phoenix.HTML
      # Core UI components and translation
      import MensaplanWeb.CoreComponents
      use Gettext, backend: MensaplanWeb.Gettext

      # Shortcut for generating JS commands
      alias Phoenix.LiveView.JS

      # Routes generation with the ~p sigil
      unquote(verified_routes())
    end
  end

  def verified_routes do
    quote do
      use Phoenix.VerifiedRoutes,
        endpoint: MensaplanWeb.Endpoint,
        router: MensaplanWeb.Router,
        statics: MensaplanWeb.static_paths()
    end
  end

  @doc """
  Puts a flash message on a LiveView socket alongside a unique nonce so
  repeated or back-to-back flashes always re-render and reset their timer.
  """
  def put_flash(%Phoenix.LiveView.Socket{} = socket, key, msg) do
    socket
    |> Phoenix.LiveView.put_flash(key, msg)
    |> Phoenix.LiveView.put_flash(
      "#{key}_id",
      Integer.to_string(System.unique_integer([:positive]))
    )
  end

  @doc """
  When used, dispatch to the appropriate controller/live_view/etc.
  """
  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end
end
