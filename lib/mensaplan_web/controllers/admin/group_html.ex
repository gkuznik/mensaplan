defmodule MensaplanWeb.Admin.GroupHTML do
  use MensaplanWeb, :html

  embed_templates "group_html/*"

  @doc """
  Renders a group form.
  """
  attr :changeset, Ecto.Changeset, required: true
  attr :action, :string, required: true
  attr :users, :list, required: true

  def group_form(assigns)
end
