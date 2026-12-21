defmodule MensaplanWeb.PageHTML do
  @moduledoc """
  This module contains pages rendered by PageController.

  See the `page_html` directory for all templates available.
  """
  use MensaplanWeb, :html

  embed_templates "page_html/*"

  attr :question, :string, required: true
  slot :inner_block, required: true

  defp faq_item(assigns) do
    ~H"""
    <section itemscope itemprop="mainEntity" itemtype="https://schema.org/Question">
      <h2 itemprop="name" class="text-xl font-bold text-gray-900 mb-1.5">
        {@question}
      </h2>
      <div itemscope itemprop="acceptedAnswer" itemtype="https://schema.org/Answer">
        <p
          itemprop="text"
          class="text-base leading-relaxed text-gray-700 [&_a]:text-blue-600 [&_a:hover]:text-blue-700 [&_a:hover]:underline"
        >
          {render_slot(@inner_block)}
        </p>
      </div>
    </section>
    """
  end

  defp external_link(href, label) do
    ~s(<a target="_blank" rel="noopener noreferrer" href="#{href}">#{label}</a>)
  end
end
