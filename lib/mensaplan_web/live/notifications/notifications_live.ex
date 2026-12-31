defmodule MensaplanWeb.NotificationsLive do
  use MensaplanWeb, :live_view

  alias Mensaplan.Accounts
  alias Mensaplan.Canteens
  alias Mensaplan.Notifications
  alias Mensaplan.Notifications.Channel
  alias Mensaplan.Notifications.Renderer
  alias Mensaplan.Notifications.Rule
  alias Mensaplan.Notifications.Schedule
  alias Mensaplan.Notifications.WebhookClient

  @test_cooldown_seconds 15

  @impl true
  def mount(%{"locale" => locale}, session, socket) do
    Gettext.put_locale(MensaplanWeb.Gettext, locale)

    user = Accounts.get_user!(session["user"].id)
    channels = Notifications.list_channels(user.id)
    rules = Notifications.list_rules(user.id)

    socket =
      socket
      |> assign(
        page_title: gettext("Notifications"),
        locale: locale,
        user: user,
        canteens: Canteens.all(),
        channels: channels,
        rules: rules,
        can_import_discord_email: Notifications.can_import_discord_email?(user, channels),
        show_channel_form: false,
        channel_kind: "email",
        webhook_type_manual: false,
        detected_webhook_type: nil,
        revealed_secret: nil,
        channel_form: build_channel_form("email"),
        editing_rule: nil,
        rule_form: build_rule_form(channels, locale),
        pattern_preview: nil,
        last_test_at: %{}
      )

    {:ok, socket}
  end

  # ---------------------------------------------------------------------------
  # Channel events
  # ---------------------------------------------------------------------------

  @impl true
  def handle_event("open_channel_form", params, socket) do
    kind = if params["kind"] == "webhook", do: "webhook", else: "email"

    {:noreply,
     assign(socket,
       show_channel_form: true,
       channel_kind: kind,
       webhook_type_manual: false,
       detected_webhook_type: nil,
       channel_form: build_channel_form(kind)
     )}
  end

  def handle_event("close_channel_form", _params, socket) do
    {:noreply, assign(socket, show_channel_form: false)}
  end

  def handle_event("switch_channel_kind", %{"kind" => kind}, socket)
      when kind in ["email", "webhook"] do
    {:noreply,
     assign(socket,
       channel_kind: kind,
       webhook_type_manual: false,
       detected_webhook_type: nil,
       channel_form: build_channel_form(kind)
     )}
  end

  def handle_event("validate_channel", %{"channel" => params} = event_params, socket) do
    kind = params["kind"] || socket.assigns.channel_kind
    target_field = event_params["_target"] || []

    manual? =
      if kind == "webhook" do
        socket.assigns.webhook_type_manual or target_field == ["channel", "webhook_type"]
      else
        false
      end

    {params, detected} =
      if kind == "webhook" do
        url = params["target"] || ""
        detected_type = if String.trim(url) != "", do: WebhookClient.detect_type(url), else: nil

        updated_params =
          if !manual? and detected_type do
            Map.put(params, "webhook_type", detected_type)
          else
            params
          end

        show_detected =
          if detected_type not in [nil, "json"] and
               updated_params["webhook_type"] == detected_type,
             do: detected_type,
             else: nil

        {updated_params, show_detected}
      else
        {params, nil}
      end

    changeset =
      %Channel{kind: kind}
      |> Notifications.change_channel(params)
      |> Map.put(:action, :validate)

    {:noreply,
     assign(socket,
       channel_kind: kind,
       webhook_type_manual: manual?,
       detected_webhook_type: detected,
       channel_form: to_form(changeset)
     )}
  end

  def handle_event("save_channel", %{"channel" => params}, socket) do
    case Notifications.create_channel(socket.assigns.user, params, locale: socket.assigns.locale) do
      {:ok, channel} ->
        socket =
          socket
          |> reload_data()
          |> assign(
            show_channel_form: false,
            revealed_secret:
              if(channel.webhook_secret,
                do: %{name: channel.name, secret: channel.webhook_secret},
                else: nil
              )
          )

        flash_msg =
          cond do
            channel.kind == "email" and is_nil(channel.verified_at) ->
              dgettext(
                "messages",
                "Channel added. Please check %{email} to verify your address.",
                email: channel.target
              )

            true ->
              dgettext("messages", "Channel \"%{name}\" added.", name: channel.name)
          end

        {:noreply, put_flash(socket, :info, flash_msg)}

      {:error, :quota_exceeded} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           dgettext("errors", "Maximum of %{count} channels reached.",
             count: Notifications.max_channels_per_user()
           )
         )}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, channel_form: to_form(changeset))}
    end
  end

  def handle_event("import_discord_email", _params, socket) do
    case Notifications.add_discord_email_channel(socket.assigns.user) do
      {:ok, channel} ->
        {:noreply,
         socket
         |> reload_data()
         |> put_flash(
           :info,
           dgettext("messages", "Discord email %{email} added and verified.",
             email: channel.target
           )
         )}

      {:error, :quota_exceeded} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           dgettext("errors", "Maximum of %{count} channels reached.",
             count: Notifications.max_channels_per_user()
           )
         )}

      {:error, _} ->
        {:noreply,
         put_flash(socket, :error, dgettext("errors", "Could not import Discord email."))}
    end
  end

  def handle_event("resend_verification", %{"id" => id}, socket) do
    with {channel_id, ""} <- Integer.parse(id),
         %Channel{} = channel <-
           Notifications.get_user_channel(socket.assigns.user.id, channel_id) do
      case Notifications.send_verification_email(channel, socket.assigns.locale) do
        {:ok, _channel} ->
          {:noreply,
           socket
           |> reload_data()
           |> put_flash(
             :info,
             dgettext("messages", "Verification email sent to %{email}.", email: channel.target)
           )}

        {:error, :cooldown} ->
          {:noreply,
           put_flash(
             socket,
             :error,
             dgettext("errors", "Please wait 2 minutes before resending a verification email.")
           )}

        {:error, _reason} ->
          {:noreply,
           put_flash(socket, :error, dgettext("errors", "Failed to send verification email."))}
      end
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("test_channel", %{"id" => id}, socket) do
    with {channel_id, ""} <- Integer.parse(id) do
      now = System.monotonic_time(:second)
      last = Map.get(socket.assigns.last_test_at, channel_id)

      if last && now - last < @test_cooldown_seconds do
        {:noreply,
         put_flash(
           socket,
           :error,
           dgettext("errors", "Please wait a few seconds before sending another test.")
         )}
      else
        case Notifications.send_test_notification(
               socket.assigns.user.id,
               channel_id,
               socket.assigns.locale
             ) do
          :ok ->
            {:noreply,
             socket
             |> assign(last_test_at: Map.put(socket.assigns.last_test_at, channel_id, now))
             |> put_flash(:info, dgettext("messages", "Test notification sent!"))}

          {:error, :unverified} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               dgettext("errors", "Verify this email address before sending notifications.")
             )}

          {:error, reason} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               dgettext("errors", "Test notification failed: %{reason}",
                 reason: to_string(reason)
               )
             )}
        end
      end
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("reenable_channel", %{"id" => id}, socket) do
    with {channel_id, ""} <- Integer.parse(id),
         {:ok, _channel} <- Notifications.reenable_channel(socket.assigns.user.id, channel_id) do
      {:noreply,
       socket
       |> reload_data()
       |> put_flash(:info, dgettext("messages", "Channel re-enabled."))}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("delete_channel", %{"id" => id}, socket) do
    with {channel_id, ""} <- Integer.parse(id),
         {:ok, _channel} <- Notifications.delete_channel(socket.assigns.user.id, channel_id) do
      {:noreply,
       socket
       |> reload_data()
       |> put_flash(:info, dgettext("messages", "Channel deleted."))}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("dismiss_secret", _params, socket) do
    {:noreply, assign(socket, revealed_secret: nil)}
  end

  # ---------------------------------------------------------------------------
  # Rule events
  # ---------------------------------------------------------------------------

  def handle_event("validate_rule", %{"rule" => params}, socket) do
    base = socket.assigns.editing_rule || %Rule{}

    changeset =
      base
      |> Notifications.change_rule(params)
      |> Map.put(:action, :validate)

    preview = compute_pattern_preview(params["pattern"], params["canteen"])

    {:noreply, assign(socket, rule_form: to_form(changeset), pattern_preview: preview)}
  end

  def handle_event("save_rule", %{"rule" => params}, socket) do
    result =
      case socket.assigns.editing_rule do
        nil -> Notifications.create_rule(socket.assigns.user, params)
        rule -> Notifications.update_rule(socket.assigns.user, rule, params)
      end

    case result do
      {:ok, _rule} ->
        msg =
          if socket.assigns.editing_rule,
            do: dgettext("messages", "Notification rule updated."),
            else: dgettext("messages", "Notification rule created.")

        {:noreply,
         socket
         |> reload_data()
         |> assign(editing_rule: nil, pattern_preview: nil)
         |> put_flash(:info, msg)}

      {:error, :quota_exceeded} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           dgettext("errors", "Maximum of %{count} notification rules reached.",
             count: Notifications.max_rules_per_user()
           )
         )}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, rule_form: to_form(changeset))}
    end
  end

  def handle_event("edit_rule", %{"id" => id}, socket) do
    with {rule_id, ""} <- Integer.parse(id),
         %Rule{} = rule <- Notifications.get_user_rule(socket.assigns.user.id, rule_id) do
      {:noreply,
       assign(socket,
         editing_rule: rule,
         rule_form: to_form(Notifications.change_rule(rule)),
         pattern_preview: compute_pattern_preview(rule.pattern, rule.canteen)
       )}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("cancel_edit_rule", _params, socket) do
    {:noreply,
     assign(socket,
       editing_rule: nil,
       pattern_preview: nil,
       rule_form: build_rule_form(socket.assigns.channels, socket.assigns.locale)
     )}
  end

  def handle_event("toggle_rule", %{"id" => id}, socket) do
    with {rule_id, ""} <- Integer.parse(id),
         {:ok, _rule} <- Notifications.toggle_rule(socket.assigns.user.id, rule_id) do
      {:noreply, reload_data(socket)}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("delete_rule", %{"id" => id}, socket) do
    with {rule_id, ""} <- Integer.parse(id),
         {:ok, _rule} <- Notifications.delete_rule(socket.assigns.user.id, rule_id) do
      editing =
        if socket.assigns.editing_rule && socket.assigns.editing_rule.id == rule_id,
          do: nil,
          else: socket.assigns.editing_rule

      {:noreply,
       socket
       |> assign(editing_rule: editing)
       |> reload_data()
       |> put_flash(:info, dgettext("messages", "Notification rule deleted."))}
    else
      _ -> {:noreply, socket}
    end
  end

  # ---------------------------------------------------------------------------
  # Template helpers
  # ---------------------------------------------------------------------------

  def channel_options(channels) do
    Enum.map(channels, fn channel ->
      suffix =
        cond do
          channel.disabled_reason != nil -> " (#{gettext("paused")})"
          not Channel.verified?(channel) -> " (#{gettext("unverified")})"
          true -> ""
        end

      {"#{channel.name} — #{Channel.masked_target(channel)}#{suffix}", channel.id}
    end)
  end

  def canteen_options(canteens) do
    [{gettext("All canteens"), ""} | Enum.map(canteens, &{&1.short_name, &1.id})]
  end

  def canteen_name(nil), do: gettext("All canteens")

  def canteen_name(canteen_id) do
    case Canteens.get(canteen_id) do
      nil -> canteen_id
      canteen -> canteen.short_name
    end
  end

  def discord_email_channel?(user, channel) do
    channel.kind == "email" and user.email_verified and is_binary(user.email) and
      String.downcase(user.email) == String.downcase(channel.target)
  end

  def preview_dish_name(dish, locale), do: Renderer.dish_title(dish, locale)

  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  defp reload_data(socket) do
    user = Accounts.get_user!(socket.assigns.user.id)
    channels = Notifications.list_channels(user.id)
    rules = Notifications.list_rules(user.id)

    rule_form =
      if socket.assigns.editing_rule do
        socket.assigns.rule_form
      else
        build_rule_form(channels, socket.assigns.locale)
      end

    assign(socket,
      user: user,
      channels: channels,
      rules: rules,
      can_import_discord_email: Notifications.can_import_discord_email?(user, channels),
      rule_form: rule_form
    )
  end

  defp build_channel_form(kind) do
    defaults =
      if kind == "webhook",
        do: %Channel{kind: "webhook", webhook_type: "json"},
        else: %Channel{kind: "email"}

    to_form(Notifications.change_channel(defaults))
  end

  defp build_rule_form(channels, locale) do
    default_channel =
      Enum.find(channels, &Channel.active?/1) || List.first(channels)

    %Rule{
      channel_id: default_channel && default_channel.id,
      lead_hours: 3,
      locale: if(locale in Rule.locales(), do: locale, else: "en"),
      enabled: true
    }
    |> Notifications.change_rule()
    |> to_form()
  end

  defp compute_pattern_preview(pattern, _canteen) when pattern in [nil, ""], do: nil

  defp compute_pattern_preview(pattern, canteen) do
    case Notifications.preview_matching_dishes(pattern, canteen) do
      {:ok, result} -> result
      {:error, _reason} -> nil
    end
  end
end
