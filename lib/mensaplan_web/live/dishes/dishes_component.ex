defmodule MensaplanWeb.DishesLive.DishesComponent do
  use MensaplanWeb, :live_component
  alias Mensaplan.Helpers
  alias Mensaplan.Mensa
  alias Mensaplan.Mensa.Dish
  import MensaplanWeb.Components.Tooltip

  @impl true
  def render(assigns) do
    ~H"""
    <div id="dish-parent" class="flex justify-center px-1">
      <.table id="dishes" rows={@dishes}>
        <:col :let={{_id, dish}} label={gettext("Dish")}>
          <.link
            href={
              "/" <>
                Gettext.get_locale(MensaplanWeb.Gettext) <>
                "/dishes/#{dish.id}?canteen=#{dish.canteen}"
            }
            class="group block"
          >
            <p class="transition-colors duration-fast group-hover:text-blue-600">
              {Dish.get_locale_name(dish)}
            </p>
            <p class="text-xs text-gray-500">
              {Gettext.dgettext(MensaplanWeb.Gettext, "dishes", dish.category)}
            </p>
          </.link>
        </:col>
        <:col :let={{_id, dish}} label={gettext("Price for students")}>
          {Helpers.price(dish)}
        </:col>
        <:col :let={{_id, dish}} :if={!@user} label={gettext("Dishlikes")}>{dish.likes}</:col>

        <:action :let={{_id, dish}} :if={@user}>
          <% liked = dish.user_likes > 0 %>
          <.icon_button
            active={liked}
            aria-label={if(liked, do: gettext("Remove like"), else: gettext("Like"))}
            phx-click={
              if(liked,
                do: JS.push("dish_unlike", value: %{id: dish.id}, target: @myself),
                else: JS.push("dish_like", value: %{id: dish.id, like: true}, target: @myself)
              )
            }
          >
            <.icon
              name={if(liked, do: "hero-hand-thumb-up-solid", else: "hero-hand-thumb-up")}
              class={["h-5 w-5 sm:h-6 sm:w-6", liked && "animate-pop"]}
            />
          </.icon_button>
        </:action>
        <:action :let={{_id, dish}} :if={@user}>
          <.tooltip content="Dishlikes">
            <span class="tabular-nums">{dish.likes}</span>
          </.tooltip>
        </:action>
        <:action :let={{_id, dish}} :if={@user}>
          <% disliked = dish.user_likes < 0 %>
          <.icon_button
            active={disliked}
            aria-label={if(disliked, do: gettext("Remove dislike"), else: gettext("Dislike"))}
            phx-click={
              if(disliked,
                do: JS.push("dish_unlike", value: %{id: dish.id}, target: @myself),
                else: JS.push("dish_like", value: %{id: dish.id, like: false}, target: @myself)
              )
            }
          >
            <.icon
              name={if(disliked, do: "hero-hand-thumb-down-solid", else: "hero-hand-thumb-down")}
              class={["h-5 w-5 sm:h-6 sm:w-6", disliked && "animate-pop"]}
            />
          </.icon_button>
        </:action>
      </.table>
    </div>
    """
  end

  @impl true
  def mount(socket) do
    Phoenix.PubSub.subscribe(Mensaplan.PubSub, "update_dish")
    {:ok, socket}
  end

  @impl true
  def handle_event("dish_like", %{"id" => dish_id, "like" => like}, socket) do
    Mensa.like_dish(socket.assigns.user.id, dish_id, like)
    Phoenix.PubSub.broadcast(Mensaplan.PubSub, "update_dish", {:update_dish, dish_id})
    {:noreply, socket}
  end

  @impl true
  def handle_event("dish_unlike", %{"id" => dish_id}, socket) do
    Mensa.unlike_dish(socket.assigns.user.id, dish_id)
    Phoenix.PubSub.broadcast(Mensaplan.PubSub, "update_dish", {:update_dish, dish_id})
    {:noreply, socket}
  end
end
