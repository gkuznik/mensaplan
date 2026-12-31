defmodule Mensaplan.Notifications.Renderer do
  @moduledoc """
  Renders bilingual (`de` / `en`) emails and webhook payloads for dish alerts,
  channel verification, and test notifications.
  """

  import Swoosh.Email

  alias Mensaplan.Canteens
  alias Mensaplan.Helpers
  alias Mensaplan.Notifications.Channel
  alias Mensaplan.Notifications.Rule
  alias Mensaplan.Notifications.Schedule

  @accent_hex "#3B82F6"
  @accent_int 0x3B82F6

  @doc """
  Returns the localized dish title, falling back to `name_de` when English is missing.
  """
  def dish_title(dish, "en") do
    if dish.name_en not in [nil, ""], do: dish.name_en, else: dish.name_de
  end

  def dish_title(dish, _de), do: dish.name_de

  @doc """
  Returns the configured `{from_name, from_email}` sender tuple.
  """
  def sender do
    cfg = Application.get_env(:mensaplan, Mensaplan.Notifications, [])

    {Keyword.get(cfg, :from_name, "Mensaplan"),
     Keyword.get(cfg, :from_email, "noreply@mensaplan.local")}
  end

  @doc """
  Builds a grouped dish alert email in the rule's locale (`de` or `en`).
  """
  def build_alert_email(
        %Channel{kind: "email"} = channel,
        %Rule{} = rule,
        %Date{} = served_date,
        occurrences,
        unsubscribe_url
      ) do
    locale = rule.locale
    date_label = Schedule.format_served_date(served_date, locale)
    items = Enum.map(occurrences, &format_occurrence(&1, locale))
    subject = alert_subject(items, date_label, locale)
    manage_url = base_url() <> "/#{locale}/notifications"

    html_body =
      render_alert_html(items, date_label, rule.pattern, manage_url, unsubscribe_url, locale)

    text_body =
      render_alert_text(items, date_label, rule.pattern, manage_url, unsubscribe_url, locale)

    new()
    |> to(channel.target)
    |> from(sender())
    |> subject(subject)
    |> header("List-Unsubscribe", "<#{unsubscribe_url}>")
    |> header("List-Unsubscribe-Post", "List-Unsubscribe=One-Click")
    |> html_body(html_body)
    |> text_body(text_body)
  end

  @doc """
  Builds an email address verification email for non-Discord email channels.
  """
  def build_verification_email(%Channel{kind: "email"} = channel, verify_url, locale) do
    {subject, heading, intro, cta, footer} =
      if locale == "de" do
        {
          "Mensaplan: E-Mail-Adresse bestätigen",
          "E-Mail-Adresse bestätigen",
          "Bitte bestätige deine E-Mail-Adresse für den Benachrichtigungskanal \"#{channel.name}\", damit Mensaplan dir Gericht-Benachrichtigungen senden darf.",
          "E-Mail-Adresse bestätigen",
          "Dieser Link ist 24 Stunden gültig. Falls du diesen Kanal nicht erstellt hast, kannst du diese E-Mail ignorieren."
        }
      else
        {
          "Mensaplan: Verify your email address",
          "Verify your email address",
          "Please confirm your email address for the notification channel \"#{channel.name}\" so Mensaplan can send you dish alerts.",
          "Verify email address",
          "This link expires in 24 hours. If you didn't add this channel, you can safely ignore this email."
        }
      end

    html = """
    <div style="font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; max-width: 560px; margin: 0 auto; padding: 24px; color: #18181b;">
      <h2 style="margin: 0 0 12px; color: #1d4ed8;">#{escape_html(heading)}</h2>
      <p style="margin: 0 0 20px; line-height: 1.5; color: #3f3f46;">#{escape_html(intro)}</p>
      <p style="margin: 0 0 24px;">
        <a href="#{escape_html(verify_url)}" style="display: inline-block; background: #{@accent_hex}; color: #ffffff; text-decoration: none; font-weight: 600; padding: 10px 18px; border-radius: 8px;">#{escape_html(cta)}</a>
      </p>
      <p style="margin: 0; font-size: 12px; color: #71717a;">#{escape_html(footer)}</p>
    </div>
    """

    text = """
    #{heading}

    #{intro}

    #{cta}: #{verify_url}

    #{footer}
    """

    new()
    |> to(channel.target)
    |> from(sender())
    |> subject(subject)
    |> html_body(html)
    |> text_body(text)
  end

  @doc """
  Builds a test email for a verified email channel.
  """
  def build_test_email(%Channel{kind: "email"} = channel, locale) do
    {subject, body} =
      if locale == "de" do
        {
          "Mensaplan: Test-Benachrichtigung",
          "Deine Mensaplan-Benachrichtigungen für den Kanal \"#{channel.name}\" funktionieren!"
        }
      else
        {
          "Mensaplan: Test notification",
          "Your Mensaplan notifications for channel \"#{channel.name}\" are working!"
        }
      end

    new()
    |> to(channel.target)
    |> from(sender())
    |> subject(subject)
    |> text_body(body)
    |> html_body("<p style=\"font-family: sans-serif;\">#{escape_html(body)}</p>")
  end

  @doc """
  Builds a webhook delivery spec for the channel's configured `webhook_type`.

  Returns either `{:json, map()}` or `{:text, binary(), headers :: [{String.t(), String.t()}]}`.
  """
  def build_webhook_payload(webhook_type, %Rule{} = rule, %Date{} = served_date, occurrences) do
    locale = rule.locale
    date_label = Schedule.format_served_date(served_date, locale)
    items = Enum.map(occurrences, &format_occurrence(&1, locale))
    title = alert_subject(items, date_label, locale)
    summary_lines = Enum.map_join(items, "\n", &format_markdown_line/1)

    case webhook_type do
      "discord" ->
        embeds =
          Enum.map(items, fn item ->
            %{
              "title" => item.title,
              "url" => item.url,
              "color" => @accent_int,
              "fields" => [
                %{
                  "name" => label(:canteen, locale),
                  "value" => item.canteen_name,
                  "inline" => true
                },
                %{"name" => label(:price, locale), "value" => item.price, "inline" => true},
                %{"name" => label(:date, locale), "value" => date_label, "inline" => true}
              ]
            }
          end)

        {:json, %{"content" => "**#{title}**", "embeds" => embeds}}

      "slack" ->
        blocks =
          [
            %{
              "type" => "header",
              "text" => %{"type" => "plain_text", "text" => String.slice(title, 0, 150)}
            }
          ] ++
            Enum.map(items, fn item ->
              %{
                "type" => "section",
                "text" => %{
                  "type" => "mrkdwn",
                  "text" => "*<#{item.url}|#{item.title}>*\n#{item.canteen_name} · #{item.price}"
                }
              }
            end)

        {:json, %{"text" => "#{title}\n#{summary_lines}", "blocks" => blocks}}

      "mattermost" ->
        attachments =
          Enum.map(items, fn item ->
            %{
              "color" => @accent_hex,
              "title" => item.title,
              "title_link" => item.url,
              "fields" => [
                %{
                  "short" => true,
                  "title" => label(:canteen, locale),
                  "value" => item.canteen_name
                },
                %{"short" => true, "title" => label(:price, locale), "value" => item.price},
                %{"short" => true, "title" => label(:date, locale), "value" => date_label}
              ]
            }
          end)

        {:json, %{"text" => "#### #{title}", "attachments" => attachments}}

      "teams" ->
        body_items =
          [
            %{
              "type" => "TextBlock",
              "text" => title,
              "weight" => "Bolder",
              "size" => "Medium",
              "wrap" => true
            }
          ] ++
            Enum.map(items, fn item ->
              %{
                "type" => "TextBlock",
                "text" => "[#{item.title}](#{item.url}) — #{item.canteen_name} (#{item.price})",
                "wrap" => true
              }
            end)

        {:json,
         %{
           "type" => "message",
           "attachments" => [
             %{
               "contentType" => "application/vnd.microsoft.card.adaptive",
               "contentUrl" => nil,
               "content" => %{
                 "$schema" => "http://adaptivecards.io/schemas/adaptive-card.json",
                 "type" => "AdaptiveCard",
                 "version" => "1.4",
                 "body" => body_items
               }
             }
           ]
         }}

      "ntfy" ->
        body =
          Enum.map_join(items, "\n", fn item ->
            "#{item.title} — #{item.canteen_name} (#{item.price})"
          end)

        click_url =
          case items do
            [first | _] -> first.url
            [] -> base_url()
          end

        {:text, body,
         [
           {"title", title},
           {"click", click_url},
           {"tags", "fork_and_knife"}
         ]}

      _json ->
        {:json,
         %{
           "event" => "dish.scheduled",
           "locale" => locale,
           "served_date" => Date.to_iso8601(served_date),
           "sent_at" => DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601(),
           "rule" => %{
             "id" => rule.id,
             "pattern" => rule.pattern,
             "canteen" => rule.canteen,
             "lead_hours" => rule.lead_hours
           },
           "dishes" =>
             Enum.map(items, fn item ->
               %{
                 "dish_id" => item.dish_id,
                 "name" => item.title,
                 "name_de" => item.name_de,
                 "name_en" => item.name_en,
                 "canteen" => item.canteen_id,
                 "canteen_name" => item.canteen_name,
                 "category" => item.category,
                 "price" => item.price,
                 "url" => item.url
               }
             end)
         }}
    end
  end

  @doc """
  Builds a test webhook payload for verifying connectivity.
  """
  def build_test_webhook_payload(webhook_type, %Channel{} = channel, locale) do
    {title, text} =
      if locale == "de" do
        {"Mensaplan Test-Benachrichtigung",
         "Dein Webhook-Kanal \"#{channel.name}\" funktioniert!"}
      else
        {"Mensaplan Test Notification", "Your webhook channel \"#{channel.name}\" is working!"}
      end

    case webhook_type do
      "discord" ->
        {:json, %{"content" => "**#{title}**\n#{text}"}}

      "slack" ->
        {:json, %{"text" => "*#{title}*\n#{text}"}}

      "mattermost" ->
        {:json, %{"text" => "#### #{title}\n#{text}"}}

      "teams" ->
        {:json,
         %{
           "type" => "message",
           "attachments" => [
             %{
               "contentType" => "application/vnd.microsoft.card.adaptive",
               "contentUrl" => nil,
               "content" => %{
                 "$schema" => "http://adaptivecards.io/schemas/adaptive-card.json",
                 "type" => "AdaptiveCard",
                 "version" => "1.4",
                 "body" => [
                   %{
                     "type" => "TextBlock",
                     "text" => title,
                     "weight" => "Bolder",
                     "wrap" => true
                   },
                   %{"type" => "TextBlock", "text" => text, "wrap" => true}
                 ]
               }
             }
           ]
         }}

      "ntfy" ->
        {:text, text, [{"title", title}, {"tags", "white_check_mark"}]}

      _json ->
        {:json,
         %{
           "event" => "channel.test",
           "channel" => channel.name,
           "message" => text,
           "sent_at" => DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
         }}
    end
  end

  defp format_occurrence(occ, locale) do
    canteen = Canteens.get(occ.canteen)
    canteen_name = (canteen && canteen.short_name) || occ.canteen
    title = dish_title(occ.dish, locale)

    %{
      dish_id: occ.dish.id,
      title: title,
      name_de: occ.dish.name_de,
      name_en: occ.dish.name_en,
      canteen_id: occ.canteen,
      canteen_name: canteen_name,
      category: occ.category || "",
      price: Helpers.price(occ),
      url: base_url() <> "/#{locale}/dishes/#{occ.dish.id}"
    }
  end

  defp alert_subject([single], date_label, "de") do
    "Mensaplan: #{single.title} am #{date_label}"
  end

  defp alert_subject(items, date_label, "de") do
    "Mensaplan: #{length(items)} passende Gerichte am #{date_label}"
  end

  defp alert_subject([single], date_label, _en) do
    "Mensaplan: #{single.title} on #{date_label}"
  end

  defp alert_subject(items, date_label, _en) do
    "Mensaplan: #{length(items)} matching dishes on #{date_label}"
  end

  defp format_markdown_line(item) do
    "- [#{item.title}](#{item.url}) — #{item.canteen_name} (#{item.price})"
  end

  defp render_alert_html(items, date_label, pattern, manage_url, unsubscribe_url, locale) do
    {heading, subheading, manage_label, unsub_label} =
      if locale == "de" do
        {
          "Gericht-Alarm für #{date_label}",
          "Passend zu deiner Regel \"#{pattern}\":",
          "Benachrichtigungen verwalten",
          "Diese Regel deaktivieren"
        }
      else
        {
          "Dish alert for #{date_label}",
          "Matching your rule \"#{pattern}\":",
          "Manage notifications",
          "Pause this rule"
        }
      end

    rows =
      Enum.map_join(items, "\n", fn item ->
        category_part =
          if item.category != "", do: " · #{escape_html(item.category)}", else: ""

        """
        <li style="margin: 0 0 12px; padding: 12px 14px; border: 1px solid #e4e4e7; border-radius: 8px; list-style: none;">
          <a href="#{escape_html(item.url)}" style="font-size: 15px; font-weight: 600; color: #1d4ed8; text-decoration: none;">#{escape_html(item.title)}</a>
          <div style="margin-top: 4px; font-size: 13px; color: #52525b;">
            #{escape_html(item.canteen_name)}#{category_part} · <strong>#{escape_html(item.price)}</strong>
          </div>
        </li>
        """
      end)

    """
    <div style="font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; max-width: 580px; margin: 0 auto; padding: 24px; color: #18181b;">
      <h2 style="margin: 0 0 6px; color: #18181b;">#{escape_html(heading)}</h2>
      <p style="margin: 0 0 18px; font-size: 14px; color: #52525b;">#{escape_html(subheading)}</p>
      <ul style="padding: 0; margin: 0 0 20px;">
        #{rows}
      </ul>
      <div style="font-size: 12px; color: #71717a; border-top: 1px solid #e4e4e7; padding-top: 14px;">
        <a href="#{escape_html(manage_url)}" style="color: #2563eb; text-decoration: none;">#{escape_html(manage_label)}</a>
        &nbsp;·&nbsp;
        <a href="#{escape_html(unsubscribe_url)}" style="color: #71717a; text-decoration: none;">#{escape_html(unsub_label)}</a>
      </div>
    </div>
    """
  end

  defp render_alert_text(items, date_label, pattern, manage_url, unsubscribe_url, locale) do
    {heading, manage_label, unsub_label} =
      if locale == "de" do
        {
          "Gericht-Alarm für #{date_label} (Regel: #{pattern})",
          "Verwalten",
          "Regel deaktivieren"
        }
      else
        {
          "Dish alert for #{date_label} (Rule: #{pattern})",
          "Manage",
          "Pause rule"
        }
      end

    lines =
      Enum.map_join(items, "\n", fn item ->
        "- #{item.title} (#{item.canteen_name}, #{item.price}) #{item.url}"
      end)

    """
    #{heading}

    #{lines}

    #{manage_label}: #{manage_url}
    #{unsub_label}: #{unsubscribe_url}
    """
  end

  defp label(:canteen, "de"), do: "Mensa"
  defp label(:canteen, _en), do: "Canteen"
  defp label(:price, "de"), do: "Preis"
  defp label(:price, _en), do: "Price"
  defp label(:date, "de"), do: "Datum"
  defp label(:date, _en), do: "Date"

  defp base_url do
    MensaplanWeb.Endpoint.url()
  end

  defp escape_html(value) do
    value
    |> to_string()
    |> Phoenix.HTML.html_escape()
    |> Phoenix.HTML.safe_to_string()
  end
end
