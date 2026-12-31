defmodule MensaplanWeb.Router do
  use MensaplanWeb, :router

  import Phoenix.LiveView.Router
  import Phoenix.LiveDashboard.Router
  import MensaplanWeb.AccessControl
  import MensaplanWeb.AuthController, only: [fetch_user_from_cookie: 2]

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {MensaplanWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_user_from_cookie
  end

  pipeline :translate do
    plug(SetLocale, gettext: MensaplanWeb.Gettext, default_locale: "en", cookie_key: "locale")
  end

  pipeline :api do
    plug :accepts, ["json"]
    plug :require_api_token
  end

  scope "/api", MensaplanWeb do
    pipe_through :api

    post "/users/auth/:auth_id", UserController, :get_or_create
    post "/groups", GroupController, :get_or_create
    post "/groups/join", GroupController, :join_group
    put "/groups/:id", GroupController, :update
    delete "/groups/:id", GroupController, :delete
    get "/positions/server/:server_id", PositionController, :positions_for_server
    post "/positions/", PositionController, :create_for_user
    delete "/positions/user/:auth_id", PositionController, :expire_for_user
  end

  scope "/auth", MensaplanWeb do
    pipe_through :browser

    get "/logout", AuthController, :delete
    delete "/logout", AuthController, :delete
    get "/:provider", AuthController, :request
    get "/:provider/callback", AuthController, :callback
    post "/:provider/callback", AuthController, :callback
  end

  scope "/admin" do
    pipe_through [:browser, :require_login, :admin_only]

    get "/", MensaplanWeb.Admin.PageController, :overview
    post "/fetch_dishes", MensaplanWeb.Admin.PageController, :fetch_dishes
    resources "/dishes", MensaplanWeb.Admin.DishController
    resources "/groups", MensaplanWeb.Admin.GroupController
    post "/groups/:id/members", MensaplanWeb.Admin.GroupController, :add_member
    delete "/groups/:id/members/:user_id", MensaplanWeb.Admin.GroupController, :remove_member
    post "/groups/:id/members/:user_id/owner", MensaplanWeb.Admin.GroupController, :make_owner
    resources "/users", MensaplanWeb.Admin.UserController
    live_dashboard "/dashboard", metrics: MensaplanWeb.Telemetry

    if Application.compile_env!(:mensaplan, :environment) == :dev,
      do: forward("/mailbox", Plug.Swoosh.MailboxPreview)
  end

  pipeline :token_post do
    plug :accepts, ["html", "text"]
  end

  scope "/:locale", MensaplanWeb do
    pipe_through [:translate, :browser]

    live "/", HomeLive
    live "/dishes/", DishesLive
    get "/dishes/:id", DishController, :show
    get "/about", PageController, :about
    get "/notifications/verify/:token", NotificationTokenController, :verify
    get "/notifications/unsubscribe/:token", NotificationTokenController, :unsubscribe
  end

  scope "/:locale", MensaplanWeb do
    pipe_through [:translate, :token_post]

    post "/notifications/unsubscribe/:token", NotificationTokenController, :unsubscribe
  end

  scope "/:locale", MensaplanWeb do
    pipe_through [:translate, :browser, :require_login]

    live "/groups/new/", HomeLive, :group_new
    live "/groups/:id", HomeLive, :group_edit
    live "/groups/:id/invite/", HomeLive, :group_invite
    live "/notifications", NotificationsLive
    get "/settings", PageController, :settings
    post "/settings", PageController, :update_settings
    get "/join/:invite", PageController, :join
    post "/join/", PageController, :join_confirm
  end

  scope "/", MensaplanWeb do
    pipe_through [:translate]

    # this is not called, but still required for the redirects
    get "/", PageController, :dummy
    get "/groups/:id", PageController, :dummy
    get "/dishes/:id", PageController, :dummy
    get "/notifications", PageController, :dummy
    get "/join/:invite", PageController, :dummy
  end
end
