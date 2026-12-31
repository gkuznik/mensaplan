defmodule MensaplanWeb.NotificationTokenController do
  use MensaplanWeb, :controller

  alias Mensaplan.Notifications

  def verify(conn, %{"locale" => locale, "token" => token}) do
    redirect_to = if get_session(conn, :user), do: "/#{locale}/notifications", else: "/#{locale}"

    case Notifications.verify_channel_by_token(token) do
      {:ok, channel} ->
        conn
        |> put_flash(
          :info,
          dgettext("messages", "Email address %{email} verified.", email: channel.target)
        )
        |> redirect(to: redirect_to)

      {:error, _reason} ->
        conn
        |> put_flash(
          :error,
          dgettext("errors", "Verification link is invalid or has expired.")
        )
        |> redirect(to: redirect_to)
    end
  end

  def unsubscribe(conn, %{"locale" => locale, "token" => token}) do
    case Notifications.unsubscribe_rule_by_token(token) do
      {:ok, _rule} ->
        if conn.method == "POST" do
          send_resp(conn, :ok, "Unsubscribed")
        else
          redirect_to =
            if get_session(conn, :user), do: "/#{locale}/notifications", else: "/#{locale}"

          conn
          |> put_flash(:info, dgettext("messages", "Notification rule has been paused."))
          |> redirect(to: redirect_to)
        end

      {:error, _reason} ->
        if conn.method == "POST" do
          send_resp(conn, :bad_request, "Invalid token")
        else
          conn
          |> put_flash(:error, dgettext("errors", "Unsubscribe link is invalid or has expired."))
          |> redirect(to: "/#{locale}")
        end
    end
  end
end
