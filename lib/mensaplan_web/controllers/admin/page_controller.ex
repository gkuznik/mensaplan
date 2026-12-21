defmodule MensaplanWeb.Admin.PageController do
  use MensaplanWeb, :controller
  import Mensaplan.Helpers

  alias Mensaplan.Canteens

  @cat_images File.ls!("priv/static/images/cats")

  def overview(conn, _params) do
    random_image = Enum.random(@cat_images)

    render(conn, :overview,
      page_title: "Admin Page",
      random_image: "/images/cats/#{random_image}",
      canteens: Canteens.all()
    )
  end

  def fetch_dishes(conn, params) do
    date = Map.get(params, "date")
    canteen = Map.get(params, "canteen", "all")

    parsed_date =
      case date do
        nil -> {:ok, local_now()}
        "" -> {:ok, local_now()}
        _ -> Date.from_iso8601(date)
      end

    with {:ok, valid_date} <- parsed_date,
         {:ok, target} <- parse_canteen(canteen) do
      {state, msg} =
        case target do
          :all ->
            GenServer.call(Mensaplan.Periodically, {:fetch_dishes, valid_date})

          canteen_id ->
            GenServer.call(Mensaplan.Periodically, {:fetch_dishes, valid_date, canteen_id})
        end

      conn
      |> put_flash(if(state == :ok, do: :info, else: :error), msg)
      |> redirect(to: ~p"/admin")
    else
      {:error, :invalid_canteen} ->
        conn
        |> put_flash(:error, "Invalid canteen selected.")
        |> redirect(to: ~p"/admin")

      {:error, reason} ->
        conn
        |> put_flash(:error, "Invalid date format: #{reason}")
        |> redirect(to: ~p"/admin")
    end
  end

  defp parse_canteen(canteen) when canteen in [nil, "", "all"], do: {:ok, :all}

  defp parse_canteen(canteen) do
    if Canteens.valid?(canteen), do: {:ok, canteen}, else: {:error, :invalid_canteen}
  end
end
