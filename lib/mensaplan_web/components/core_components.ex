defmodule MensaplanWeb.CoreComponents do
  @moduledoc """
  Provides core UI components.

  At first glance, this module may seem daunting, but its goal is to provide
  core building blocks for your application, such as modals, tables, and
  forms. The components consist mostly of markup and are well-documented
  with doc strings and declarative assigns. You may customize and style
  them in any way you want, based on your application growth and needs.

  The default components use Tailwind CSS, a utility-first CSS framework.
  See the [Tailwind CSS documentation](https://tailwindcss.com) to learn
  how to customize them or feel free to swap in another framework altogether.

  Icons are provided by [heroicons](https://heroicons.com). See `icon/1` for usage.
  """
  use Phoenix.Component

  alias Phoenix.LiveView.JS
  use Gettext, backend: MensaplanWeb.Gettext

  @doc """
  Renders a user avatar.

  ## Examples

      <.avatar user={@user} style="top: 0"/>

  """
  attr :user, :map, required: true
  attr :img_class, :string, default: ""
  attr :rest, :global, doc: "arbitrary HTML attributes to add to the container"

  def avatar(assigns) do
    avatar =
      if assigns.user.avatar == nil || String.length(String.trim(assigns.user.avatar)) == 0 do
        "https://ui-avatars.com/api/?name=" <> String.first(assigns.user.name)
      else
        Mensaplan.Helpers.proxy_image(assigns.user.avatar)
      end

    assigns = assign(assigns, :avatar, avatar)
    import MensaplanWeb.Components.Tooltip

    ~H"""
    <div title={@user.name} {@rest}>
      <.tooltip content={@user.name || ""}>
        <img
          src={@avatar}
          alt={"Avatar of " <> (@user.name || "User")}
          class={["w-12 h-12 max-w-none rounded-full", @img_class]}
          draggable="false"
        />
      </.tooltip>
    </div>
    """
  end

  @doc """
  Renders a canteen switcher tab bar.

  When `href_fn` is provided, each tab renders as a link to `href_fn.(canteen)`.
  Otherwise, each tab renders as a button triggering `phx-click={@on_select}` with
  `phx-value-canteen={canteen.id}`.
  """
  attr :canteens, :list, required: true
  attr :selected_canteen, :map, required: true
  attr :counts, :map, default: %{}
  attr :on_select, :string, default: "select_canteen"
  attr :href_fn, :any, default: nil
  attr :show_name, :boolean, default: false
  attr :class, :string, default: ""

  def canteen_switcher(assigns) do
    ~H"""
    <div class={@class}>
      <div
        class="flex flex-wrap items-center justify-center gap-2 mb-3"
        role="tablist"
        aria-label={gettext("Canteen")}
      >
        <%= for canteen <- @canteens do %>
          <% active = canteen.id == @selected_canteen.id %>
          <% count = Map.get(@counts, canteen.id, 0) %>
          <% tab_classes = [
            "inline-flex items-center gap-2 rounded-lg px-3.5 py-2 text-sm font-semibold border",
            "transition-[background-color,color,border-color,transform,box-shadow] duration-fast ease-out-expo active:scale-[0.97]",
            if(active,
              do: "bg-blue-600 text-white border-blue-600 shadow-sm",
              else: "bg-gray-100 text-gray-700 border-gray-200 hover:bg-gray-200"
            )
          ] %>
          <%= if @href_fn do %>
            <.link
              href={@href_fn.(canteen)}
              role="tab"
              id={"canteen-tab-#{canteen.id}"}
              aria-selected={to_string(active)}
              title={canteen.name}
              class={tab_classes}
            >
              <.canteen_tab_content canteen={canteen} active={active} count={count} />
            </.link>
          <% else %>
            <button
              type="button"
              role="tab"
              id={"canteen-tab-#{canteen.id}"}
              aria-selected={to_string(active)}
              title={canteen.name}
              phx-click={@on_select}
              phx-value-canteen={canteen.id}
              class={tab_classes}
            >
              <.canteen_tab_content canteen={canteen} active={active} count={count} />
            </button>
          <% end %>
        <% end %>
      </div>

      <p :if={@show_name} class="text-center text-xs text-gray-500 mb-2">
        {@selected_canteen.name}
      </p>
    </div>
    """
  end

  attr :canteen, :map, required: true
  attr :active, :boolean, required: true
  attr :count, :integer, required: true

  defp canteen_tab_content(assigns) do
    ~H"""
    <span
      :if={@canteen.floor}
      class={[
        "rounded px-1.5 py-0.5 text-xs font-bold tracking-wide transition-colors duration-fast",
        if(@active, do: "bg-blue-500 text-white", else: "bg-gray-200 text-gray-600")
      ]}
    >
      {@canteen.floor}
    </span>
    <span>{@canteen.short_name}</span>
    <span
      :if={@count > 0}
      class={[
        "inline-flex items-center justify-center min-w-[1.25rem] h-5 px-1.5 rounded-full text-xs font-bold tabular-nums transition-colors duration-fast",
        if(@active, do: "bg-white/20 text-white", else: "bg-blue-100 text-blue-700")
      ]}
    >
      {@count}
    </span>
    """
  end

  @doc """
  Renders a modal.

  ## Examples

      <.modal id="confirm-modal">
        This is a modal.
      </.modal>

  JS commands may be passed to the `:on_cancel` to configure
  the closing/cancel event, for example:

      <.modal id="confirm" on_cancel={JS.navigate(~p"/posts")}>
        This is another modal.
      </.modal>

  """
  attr :id, :string, required: true
  attr :show, :boolean, default: false
  attr :on_cancel, JS, default: %JS{}
  slot :inner_block, required: true

  def modal(assigns) do
    ~H"""
    <div
      id={@id}
      phx-mounted={@show && show_modal(@id)}
      phx-remove={hide_modal(@id)}
      data-cancel={JS.exec(@on_cancel, "phx-remove")}
      class="relative z-50 hidden"
    >
      <div id={"#{@id}-bg"} class="bg-zinc-50/90 fixed inset-0 transition-opacity" aria-hidden="true" />
      <div
        class="fixed inset-0 overflow-y-auto"
        aria-labelledby={"#{@id}-title"}
        aria-describedby={"#{@id}-description"}
        role="dialog"
        aria-modal="true"
        tabindex="0"
      >
        <div class="flex min-h-full items-center justify-center">
          <div class="w-full max-w-3xl p-4 sm:p-6 lg:py-8">
            <.focus_wrap
              id={"#{@id}-container"}
              phx-window-keydown={JS.exec("data-cancel", to: "##{@id}")}
              phx-key="escape"
              phx-click-away={JS.exec("data-cancel", to: "##{@id}")}
              class="shadow-zinc-700/10 ring-zinc-700/10 relative hidden rounded-2xl bg-white p-14 shadow-lg ring-1 transition"
            >
              <div class="absolute top-6 right-5">
                <button
                  phx-click={JS.exec("data-cancel", to: "##{@id}")}
                  type="button"
                  class="-m-3 flex-none p-3 opacity-20 hover:opacity-40"
                  aria-label={gettext("close")}
                >
                  <.icon name="hero-x-mark-solid" class="h-5 w-5" />
                </button>
              </div>
              <div id={"#{@id}-content"}>
                {render_slot(@inner_block)}
              </div>
            </.focus_wrap>
          </div>
        </div>
      </div>
    </div>
    """
  end

  @doc """
  Renders flash notices.

  ## Examples

      <.flash kind={:info} flash={@flash} />
      <.flash kind={:info} phx-mounted={show("#flash")}>Welcome Back!</.flash>
  """
  attr :id, :string, doc: "the optional id of flash container"
  attr :flash, :map, default: %{}, doc: "the map of flash messages to display"
  attr :title, :string, default: nil
  attr :kind, :atom, values: [:info, :error], doc: "used for styling and flash lookup"

  attr :auto_dismiss, :integer,
    default: nil,
    doc: "milliseconds before auto-dismissing (defaults to 4000 for :info)"

  attr :rest, :global, doc: "the arbitrary HTML attributes to add to the flash container"

  slot :inner_block, doc: "the optional inner block that renders the flash message"

  def flash(assigns) do
    assigns = assign_new(assigns, :id, fn -> "flash-#{assigns.kind}" end)

    dom_id =
      case Phoenix.Flash.get(assigns.flash, "#{assigns.kind}_id") do
        nil -> assigns.id
        nonce -> "#{assigns.id}-#{nonce}"
      end

    assigns =
      assigns
      |> assign(:dom_id, dom_id)
      |> assign(:dismiss_ms, assigns.auto_dismiss || if(assigns.kind == :info, do: 4000))

    ~H"""
    <div
      :if={msg = render_slot(@inner_block) || Phoenix.Flash.get(@flash, @kind)}
      id={@dom_id}
      data-flash
      phx-click={JS.push("lv:clear-flash", value: %{key: @kind}) |> hide("##{@dom_id}")}
      role="alert"
      class={[
        "group pointer-events-auto relative w-full cursor-pointer items-center gap-2.5 overflow-hidden rounded-xl px-4 py-3.5 shadow-md ring-1",
        if(@rest[:hidden], do: "hidden", else: "flex"),
        @kind == :info && "bg-emerald-50 text-emerald-800 ring-emerald-500 fill-cyan-900",
        @kind == :error && "bg-rose-50 text-rose-900 ring-rose-500 fill-rose-900"
      ]}
      {@rest}
    >
      <.icon :if={@kind == :info} name="hero-information-circle-mini" class="h-5 w-5 shrink-0" />
      <.icon :if={@kind == :error} name="hero-exclamation-circle-mini" class="h-5 w-5 shrink-0" />
      <div class="min-w-0 flex-1 text-base leading-6">
        <p :if={@title} class="font-semibold">{@title}</p>
        <p class={if(@title, do: "mt-0.5", else: "font-medium")}>{msg}</p>
      </div>
      <button
        type="button"
        class="group/close -my-1.5 -mr-1.5 flex shrink-0 items-center justify-center p-1.5"
        aria-label={gettext("close")}
      >
        <.icon
          name="hero-x-mark-solid"
          class="h-5 w-5 opacity-40 transition-opacity duration-fast group-hover/close:opacity-70"
        />
      </button>
      <div
        :if={@dismiss_ms}
        data-flash-progress
        aria-hidden="true"
        style={"--flash-dismiss-ms: #{@dismiss_ms}ms"}
        class={[
          "pointer-events-none absolute inset-x-0 bottom-0 h-1 origin-left motion-reduce:opacity-0",
          @kind == :info && "bg-emerald-500/50",
          @kind == :error && "bg-rose-500/50"
        ]}
      />
    </div>
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div
      id={@id}
      class="pointer-events-none fixed inset-x-4 bottom-4 sm:inset-x-auto sm:top-4 sm:right-4 sm:bottom-auto sm:w-96 z-50 flex flex-col items-center sm:items-end gap-2"
    >
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />
      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={
          JS.show(
            to: ".phx-client-error #client-error",
            display: "flex",
            transition: show_transition()
          )
        }
        phx-connected={hide("#client-error")}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 h-3 w-3 animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={
          JS.show(
            to: ".phx-server-error #server-error",
            display: "flex",
            transition: show_transition()
          )
        }
        phx-connected={hide("#server-error")}
        hidden
      >
        {gettext("Hang in there while we get back on track")}
        <.icon name="hero-arrow-path" class="ml-1 h-3 w-3 animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Renders a simple form.

  ## Examples

      <.simple_form for={@form} phx-change="validate" phx-submit="save">
        <.input field={@form[:email]} label="Email"/>
        <.input field={@form[:username]} label="Username" />
        <:actions>
          <.button>Save</.button>
        </:actions>
      </.simple_form>
  """
  attr :for, :any, required: true, doc: "the datastructure for the form"
  attr :as, :any, default: nil, doc: "the server side parameter to collect all input under"

  attr :rest, :global,
    include: ~w(autocomplete name rel action enctype method novalidate target multipart),
    doc: "the arbitrary HTML attributes to apply to the form tag"

  slot :inner_block, required: true
  slot :actions, doc: "the slot for form actions, such as a submit button"

  def simple_form(assigns) do
    ~H"""
    <.form :let={f} for={@for} as={@as} {@rest}>
      <div class="flex flex-col gap-4 bg-white">
        {render_slot(@inner_block, f)}
        <div :for={action <- @actions} class="mt-2 flex items-center justify-between gap-6">
          {render_slot(action, f)}
        </div>
      </div>
    </.form>
    """
  end

  @doc """
  Renders a button or button-styled link.

  When `href`, `navigate`, or `patch` is provided, renders a `<.link>` with the
  same styling and motion behavior as a `<button>`.

  ## Examples

      <.button>Send!</.button>
      <.button variant="secondary" phx-click="go" class="ml-2">Send!</.button>
      <.button href="/auth/discord" size="lg">Sign In</.button>
  """
  attr :type, :string, default: nil
  attr :variant, :string, default: "primary", values: ~w(primary secondary outline danger ghost)
  attr :size, :string, default: "md", values: ~w(sm md lg)
  attr :class, :string, default: nil
  attr :rest, :global, include: ~w(disabled download form name value href navigate patch method)

  slot :inner_block, required: true

  def button(%{rest: rest} = assigns) do
    assigns =
      assign(assigns, :classes, [
        "phx-submit-loading:opacity-75 inline-flex items-center justify-center rounded-lg font-semibold leading-6",
        "transition-[background-color,color,border-color,transform,box-shadow] duration-fast ease-out-expo",
        "active:scale-[0.98] disabled:active:scale-100",
        button_size_classes(assigns.size),
        button_variant_classes(assigns.variant),
        assigns.class
      ])

    if rest[:href] || rest[:navigate] || rest[:patch] do
      ~H"""
      <.link class={@classes} {@rest}>
        {render_slot(@inner_block)}
      </.link>
      """
    else
      ~H"""
      <button type={@type} class={@classes} {@rest}>
        {render_slot(@inner_block)}
      </button>
      """
    end
  end

  defp button_size_classes("sm"), do: "py-1.5 px-2.5 text-xs"
  defp button_size_classes("md"), do: "py-2 px-3 text-sm"
  defp button_size_classes("lg"), do: "py-3 sm:py-2 px-6 text-sm"

  defp button_variant_classes("primary"),
    do: "bg-blue-500 hover:bg-blue-600 text-white active:text-white/80"

  defp button_variant_classes("secondary"),
    do: "bg-gray-200/75 hover:bg-gray-300/80 text-gray-900"

  defp button_variant_classes("outline"),
    do: "bg-gray-100 hover:bg-gray-200 text-gray-900 border border-gray-300"

  defp button_variant_classes("danger"),
    do: "bg-red-600 hover:bg-red-700 text-white active:text-white/80"

  defp button_variant_classes("ghost"),
    do: "bg-transparent hover:bg-gray-100 text-gray-700"

  @doc """
  Renders an icon-only interactive button.

  ## Examples

      <.icon_button aria-label="Like" phx-click="like">
        <.icon name="hero-hand-thumb-up" />
      </.icon_button>
  """
  attr :type, :string, default: "button"
  attr :active, :boolean, default: false
  attr :class, :string, default: nil
  attr :rest, :global, include: ~w(disabled form name value title)

  slot :inner_block, required: true

  def icon_button(assigns) do
    ~H"""
    <button
      type={@type}
      class={[
        "inline-flex items-center justify-center rounded-lg p-1 sm:p-1.5",
        "transition-[background-color,color,transform,opacity] duration-fast ease-out-expo",
        "hover:scale-105 active:scale-90 phx-click-loading:scale-95 phx-click-loading:opacity-60",
        if(@active,
          do: "text-blue-600 hover:bg-blue-50",
          else: "text-zinc-600 hover:bg-zinc-100 hover:text-blue-600"
        ),
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  @doc """
  Renders an input with label and error messages.

  A `Phoenix.HTML.FormField` may be passed as argument,
  which is used to retrieve the input name, id, and values.
  Otherwise all attributes may be passed explicitly.

  ## Types

  This function accepts all HTML input types, considering that:

    * You may also set `type="select"` to render a `<select>` tag

    * `type="checkbox"` is used exclusively to render boolean values

    * For live file uploads, see `Phoenix.Component.live_file_input/1`

  See https://developer.mozilla.org/en-US/docs/Web/HTML/Element/input
  for more information. Unsupported types, such as hidden and radio,
  are best written directly in your templates.

  ## Examples

      <.input field={@form[:email]} type="email" />
      <.input name="my-input" errors={["oh no!"]} />
  """
  attr :id, :any, default: nil
  attr :name, :any
  attr :label, :string, default: nil
  attr :value, :any

  attr :type, :string,
    default: "text",
    values: ~w(checkbox color date datetime-local email file month number password
               range search select tel text textarea time url week)

  attr :field, Phoenix.HTML.FormField,
    doc: "a form field struct retrieved from the form, for example: @form[:email]"

  attr :errors, :list, default: []
  attr :checked, :boolean, doc: "the checked flag for checkbox inputs"
  attr :prompt, :string, default: nil, doc: "the prompt for select inputs"
  attr :options, :list, doc: "the options to pass to Phoenix.HTML.Form.options_for_select/2"
  attr :multiple, :boolean, default: false, doc: "the multiple flag for select inputs"

  attr :rest, :global,
    include: ~w(accept autocomplete capture cols disabled form list max maxlength min minlength
                multiple pattern placeholder readonly required rows size step)

  slot :inner_block

  def input(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    errors = if Phoenix.Component.used_input?(field), do: field.errors, else: []

    assigns
    |> assign(field: nil, id: assigns.id || field.id)
    |> assign(:errors, Enum.map(errors, &translate_error(&1)))
    |> assign_new(:name, fn -> if assigns.multiple, do: field.name <> "[]", else: field.name end)
    |> assign_new(:value, fn -> field.value end)
    |> input()
  end

  def input(%{type: "checkbox"} = assigns) do
    assigns =
      assign_new(assigns, :checked, fn ->
        Phoenix.HTML.Form.normalize_value("checkbox", assigns[:value])
      end)

    ~H"""
    <div phx-feedback-for={@name}>
      <label class="flex items-center gap-4 text-sm leading-6 text-zinc-600">
        <input type="hidden" name={@name} value="false" />
        <input
          type="checkbox"
          id={@id}
          name={@name}
          value="true"
          checked={@checked}
          class="rounded border-zinc-300 text-blue-500 focus:ring-0"
          {@rest}
        />
        {@label}
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "select"} = assigns) do
    ~H"""
    <div phx-feedback-for={@name}>
      <.label for={@id}>{@label}</.label>
      <select
        id={@id}
        name={@name}
        class="mt-2 block w-full rounded-md border border-gray-300 bg-white shadow-sm focus:border-zinc-400 focus:ring-0 sm:text-sm"
        multiple={@multiple}
        {@rest}
      >
        <option :if={@prompt} value="">{@prompt}</option>
        {Phoenix.HTML.Form.options_for_select(@options, @value)}
      </select>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "textarea"} = assigns) do
    ~H"""
    <div phx-feedback-for={@name}>
      <.label for={@id}>{@label}</.label>
      <textarea
        id={@id}
        name={@name}
        class={[
          "mt-2 block w-full rounded-lg text-zinc-900 focus:ring-0 sm:text-sm sm:leading-6 min-h-[6rem]",
          @errors == [] && "border-zinc-300 focus:border-zinc-400",
          @errors != [] && "border-rose-400 focus:border-rose-400"
        ]}
        {@rest}
      ><%= Phoenix.HTML.Form.normalize_value("textarea", @value) %></textarea>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  # All other inputs text, datetime-local, url, password, etc. are handled here...
  def input(assigns) do
    ~H"""
    <div phx-feedback-for={@name}>
      <.label for={@id}>{@label}</.label>
      <input
        type={@type}
        name={@name}
        id={@id}
        value={Phoenix.HTML.Form.normalize_value(@type, @value)}
        class={[
          "mt-2 block w-full rounded-lg text-zinc-900 focus:ring-0 sm:text-sm sm:leading-6",
          @errors == [] && "border-zinc-300 focus:border-zinc-400",
          @errors != [] && "border-rose-400 focus:border-rose-400"
        ]}
        {@rest}
      />
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  @doc """
  Renders a label.
  """
  attr :for, :string, default: nil
  slot :inner_block, required: true

  def label(assigns) do
    ~H"""
    <label for={@for} class="block text-sm font-semibold leading-6 text-zinc-800">
      {render_slot(@inner_block)}
    </label>
    """
  end

  @doc """
  Generates a generic error message.
  """
  slot :inner_block, required: true

  def error(assigns) do
    ~H"""
    <p class="mt-3 flex gap-3 text-sm leading-6 text-rose-600">
      <.icon name="hero-exclamation-circle-mini" class="mt-0.5 h-5 w-5 flex-none" />
      {render_slot(@inner_block)}
    </p>
    """
  end

  @doc """
  Renders a header with title.
  """
  attr :class, :string, default: nil

  slot :inner_block, required: true
  slot :subtitle
  slot :actions

  def header(assigns) do
    ~H"""
    <header class={["mt-3", @actions != [] && "flex items-center justify-between gap-6", @class]}>
      <div>
        <h1 class="text-lg font-semibold leading-8 text-zinc-800">
          {render_slot(@inner_block)}
        </h1>
        <p :if={@subtitle != []} class="mt-2 leading-6 text-zinc-600">
          {render_slot(@subtitle)}
        </p>
      </div>
      <div class="flex-none">{render_slot(@actions)}</div>
    </header>
    """
  end

  @doc ~S"""
  Renders a table with generic styling.

  ## Examples

      <.table id="users" rows={@users}>
        <:col :let={user} label="id"><%= user.id %></:col>
        <:col :let={user} label="username"><%= user.username %></:col>
      </.table>
  """
  attr :id, :string, required: true
  attr :rows, :list, required: true
  attr :row_id, :any, default: nil, doc: "the function for generating the row id"
  attr :row_click, :any, default: nil, doc: "the function for handling phx-click on each row"

  attr :row_item, :any,
    default: &Function.identity/1,
    doc: "the function for mapping each row before calling the :col and :action slots"

  slot :col, required: true do
    attr :label, :string
  end

  slot :action, doc: "the slot for showing user actions in the last table column"

  def table(assigns) do
    assigns =
      with %{rows: %Phoenix.LiveView.LiveStream{}} <- assigns do
        assign(assigns, row_id: assigns.row_id || fn {id, _item} -> id end)
      end

    ~H"""
    <div class="max-w-full overflow-x-auto sm:overflow-visible">
      <table class="my-5 w-full">
        <thead class="text-sm text-left leading-6 text-zinc-500">
          <tr>
            <th :for={col <- @col} class="pb-4 pr-1 sm:px-2 font-normal">
              {col[:label]}
            </th>
            <th :if={@action != []} class="pb-4 sm:px-2">
              <span class="sr-only">{gettext("Actions")}</span>
            </th>
          </tr>
        </thead>
        <tbody
          id={@id}
          phx-update={match?(%Phoenix.LiveView.LiveStream{}, @rows) && "stream"}
          class="divide-y divide-zinc-100 border-t border-zinc-200 text-sm leading-6 text-zinc-700"
        >
          <tr
            :for={row <- @rows}
            id={@row_id && @row_id.(row)}
            class="transition-colors duration-fast hover:bg-zinc-50"
          >
            <td
              :for={{col, i} <- Enum.with_index(@col)}
              phx-click={@row_click && @row_click.(row)}
              class={[
                "py-2 md:py-4 pr-1 sm:px-2 [overflow-wrap:anywhere] hyphens-auto",
                i == 0 && "font-semibold text-zinc-900",
                @row_click && "hover:cursor-pointer"
              ]}
            >
              {render_slot(col, @row_item.(row))}
            </td>
            <td :if={@action != []} class="py-2 md:py-4 sm:px-2">
              <div class="flex items-center justify-end gap-1 sm:gap-2 whitespace-nowrap font-medium">
                <span
                  :for={action <- @action}
                  class="inline-flex items-center font-semibold text-zinc-900 transition-colors duration-fast hover:text-blue-500"
                >
                  {render_slot(action, @row_item.(row))}
                </span>
              </div>
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  @doc """
  Renders a data list.

  ## Examples

      <.list>
        <:item title="Title"><%= @post.title %></:item>
        <:item title="Views"><%= @post.views %></:item>
      </.list>
  """
  slot :item, required: true do
    attr :title, :string, required: true
  end

  def list(assigns) do
    ~H"""
    <dl class="my-5 divide-y divide-zinc-100">
      <div :for={item <- @item} class="flex gap-4 py-4 leading-6 sm:gap-8">
        <dt class="w-1/2 flex-none text-zinc-500">{item.title}</dt>
        <dd class="text-zinc-700">{render_slot(item)}</dd>
      </div>
    </dl>
    """
  end

  @doc """
  Renders a back navigation link.

  ## Examples

      <.back navigate={~p"/posts"}>Back to posts</.back>
  """
  attr :navigate, :any, required: true
  slot :inner_block, required: true

  def back(assigns) do
    ~H"""
    <div class="mt-16">
      <.link
        navigate={@navigate}
        class="group inline-flex items-center gap-1 text-sm font-semibold leading-6 text-zinc-900 transition-colors duration-fast hover:text-zinc-700"
      >
        <.icon
          name="hero-arrow-left-solid"
          class="h-3 w-3 transition-transform duration-fast ease-out-expo group-hover:-translate-x-0.5"
        />
        {render_slot(@inner_block)}
      </.link>
    </div>
    """
  end

  @doc """
  Renders a [Heroicon](https://heroicons.com).

  Heroicons come in three styles – outline, solid, and mini.
  By default, the outline style is used, but solid and mini may
  be applied by using the `-solid` and `-mini` suffix.

  You can customize the size and colors of the icons by setting
  width, height, and background color classes.

  Icons are extracted from the `deps/heroicons` directory and bundled within
  your compiled app.css by the plugin in your `assets/tailwind.config.js`.

  ## Examples

      <.icon name="hero-x-mark-solid" />
      <.icon name="hero-arrow-path" class="ml-1 w-3 h-3 animate-spin" />
  """
  attr :name, :string, required: true
  attr :class, :any, default: nil

  def icon(%{name: "hero-" <> _} = assigns) do
    ~H"""
    <span class={[@name, @class]} />
    """
  end

  ## JS Commands

  def show(js \\ %JS{}, selector) do
    JS.show(js, to: selector, transition: show_transition())
  end

  defp show_transition do
    {"transition-[opacity,transform] ease-out-expo duration-normal",
     "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95",
     "opacity-100 translate-y-0 sm:scale-100"}
  end

  def hide(js \\ %JS{}, selector) do
    JS.hide(js,
      to: selector,
      time: 200,
      transition:
        {"transition-[opacity,transform] ease-in duration-normal",
         "opacity-100 translate-y-0 sm:scale-100",
         "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95"}
    )
  end

  def show_modal(js \\ %JS{}, id) when is_binary(id) do
    js
    |> JS.show(to: "##{id}")
    |> JS.show(
      to: "##{id}-bg",
      transition: {"transition-opacity ease-out duration-normal", "opacity-0", "opacity-100"}
    )
    |> show("##{id}-container")
    |> JS.add_class("overflow-hidden", to: "body")
    |> JS.focus_first(to: "##{id}-content")
  end

  def hide_modal(js \\ %JS{}, id) do
    js
    |> JS.hide(
      to: "##{id}-bg",
      transition: {"transition-opacity ease-in duration-fast", "opacity-100", "opacity-0"}
    )
    |> hide("##{id}-container")
    |> JS.hide(to: "##{id}", transition: {"block", "block", "hidden"})
    |> JS.remove_class("overflow-hidden", to: "body")
    |> JS.pop_focus()
  end

  @doc """
  Translates an error message using gettext.
  """
  def translate_error({msg, opts}) do
    # When using gettext, we typically pass the strings we want
    # to translate as a static argument:
    #
    #     # Translate the number of files with plural rules
    #     dngettext("errors", "1 file", "%{count} files", count)
    #
    # However the error messages in our forms and APIs are generated
    # dynamically, so we need to translate them by calling Gettext
    # with our gettext backend as first argument. Translations are
    # available in the errors.po file (as we use the "errors" domain).
    if count = opts[:count] do
      Gettext.dngettext(MensaplanWeb.Gettext, "errors", msg, msg, count, opts)
    else
      Gettext.dgettext(MensaplanWeb.Gettext, "errors", msg, opts)
    end
  end

  @doc """
  Translates the errors for a field from a keyword list of errors.
  """
  def translate_errors(errors, field) when is_list(errors) do
    for {^field, {msg, opts}} <- errors, do: translate_error({msg, opts})
  end
end
