defmodule MensaplanWeb.NotificationsLiveTest do
  use MensaplanWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions
  import Mensaplan.AccountsFixtures
  import Mensaplan.MensaFixtures

  alias Mensaplan.Notifications
  alias Mensaplan.Notifications.Channel
  alias Mensaplan.Repo

  test "redirects unauthenticated visitors to /", %{conn: conn} do
    conn = get(conn, ~p"/en/notifications")
    assert redirected_to(conn) == "/"
  end

  test "imports verified Discord email in one click and creates a dish alert rule with live preview",
       %{conn: conn} do
    user =
      user_fixture(%{
        name: "Discord User",
        email: "discord.user@tum.de",
        email_verified: true
      })

    dish_fixture(%{
      name_de: "Pfannkuchen mit Apfelmus",
      name_en: "Pancakes with apple sauce",
      canteen: "mensa-garching"
    })

    conn = init_test_session(conn, %{user: user})
    {:ok, view, html} = live(conn, ~p"/en/notifications")

    assert html =~ "discord.user@tum.de"
    assert has_element?(view, "#import-discord-email-btn")

    # Import verified Discord email
    html = view |> element("#import-discord-email-btn") |> render_click()
    assert html =~ "Verified via Discord"
    refute has_element?(view, "#import-discord-email-btn")

    [channel] = Notifications.list_channels(user.id)
    assert Channel.verified?(channel)

    # Validate rule pattern triggers live dish match preview
    html =
      view
      |> form("#rule-form", %{
        rule: %{
          pattern: "pfannkuchen*",
          canteen: "mensa-garching",
          lead_hours: "18",
          locale: "de",
          channel_id: channel.id
        }
      })
      |> render_change()

    assert html =~ "Matches 1 known dish"
    assert html =~ "Pancakes with apple sauce"

    # Submit rule
    html =
      view
      |> form("#rule-form", %{
        rule: %{
          pattern: "pfannkuchen*",
          canteen: "mensa-garching",
          lead_hours: "18",
          locale: "de",
          channel_id: channel.id
        }
      })
      |> render_submit()

    assert html =~ "Notification rule created."
    assert html =~ "pfannkuchen*"
    assert html =~ "18:00 · Day before"

    [rule] = Notifications.list_rules(user.id)
    assert rule.pattern == "pfannkuchen*"
    assert rule.canteen == "mensa-garching"
    assert rule.lead_hours == 18
    assert rule.locale == "de"

    # Toggle pause/resume
    html =
      view
      |> element("#rule-#{rule.id} button", "Pause")
      |> render_click()

    assert html =~ "Paused"
    refute Notifications.get_user_rule(user.id, rule.id).enabled
  end

  test "adding another email requires verification via signed token link", %{conn: conn} do
    user = user_fixture(%{name: "Custom Email User"})
    conn = init_test_session(conn, %{user: user})
    {:ok, view, _html} = live(conn, ~p"/en/notifications")

    view |> element("#add-email-channel-btn") |> render_click()

    html =
      view
      |> form("#channel-form", %{
        channel: %{
          kind: "email",
          name: "TUM Mail",
          target: "student@tum.de"
        }
      })
      |> render_submit()

    assert html =~ "Pending verification"
    assert_email_sent(to: "student@tum.de", subject: "Mensaplan: Verify your email address")

    [channel] = Notifications.list_channels(user.id)
    refute Channel.verified?(channel)

    token = Notifications.verification_token(channel)
    verify_conn = get(conn, ~p"/en/notifications/verify/#{token}")
    assert redirected_to(verify_conn) == "/en/notifications"

    assert Channel.verified?(Repo.get!(Channel, channel.id))
  end

  test "webhook form auto-detects Mattermost from URL and lets user override type", %{conn: conn} do
    user = user_fixture(%{name: "Webhook User"})
    conn = init_test_session(conn, %{user: user})
    {:ok, view, _html} = live(conn, ~p"/en/notifications")

    view |> element("#add-webhook-channel-btn") |> render_click()

    html =
      view
      |> form("#channel-form", %{
        channel: %{
          kind: "webhook",
          name: "TUM Mattermost",
          target: "https://mattermost.in.tum.de/hooks/abc123456"
        }
      })
      |> render_change()

    assert html =~ "Auto-detected: Mattermost"

    # Manual override to Slack sticks even on subsequent changes
    html =
      view
      |> form("#channel-form", %{
        channel: %{
          kind: "webhook",
          name: "TUM Mattermost",
          target: "https://mattermost.in.tum.de/hooks/abc123456",
          webhook_type: "slack"
        }
      })
      |> render_change(%{"_target" => ["channel", "webhook_type"]})

    refute html =~ "Auto-detected: Mattermost"
  end

  test "GET and RFC 8058 POST unsubscribe endpoints disable the rule without login", %{conn: conn} do
    user = user_fixture(%{email: "unsub@tum.de", email_verified: true})
    {:ok, channel} = Notifications.add_discord_email_channel(user)

    {:ok, rule1} =
      Notifications.create_rule(user, %{
        "channel_id" => channel.id,
        "pattern" => "pfannkuchen*",
        "lead_hours" => 3,
        "locale" => "en"
      })

    {:ok, rule2} =
      Notifications.create_rule(user, %{
        "channel_id" => channel.id,
        "pattern" => "*schnitzel*",
        "lead_hours" => 3,
        "locale" => "de"
      })

    # GET unsubscribe
    token1 = Notifications.unsubscribe_token(rule1)
    get_conn = get(conn, ~p"/en/notifications/unsubscribe/#{token1}")
    assert redirected_to(get_conn) == "/en"
    refute Notifications.get_user_rule(user.id, rule1.id).enabled

    # RFC 8058 one-click POST unsubscribe (no CSRF session)
    token2 = Notifications.unsubscribe_token(rule2)

    post_conn =
      post(conn, ~p"/de/notifications/unsubscribe/#{token2}", %{
        "List-Unsubscribe" => "One-Click"
      })

    assert response(post_conn, 200) == "Unsubscribed"
    refute Notifications.get_user_rule(user.id, rule2.id).enabled
  end
end
