# app/services/renderer/text/narrative.rb
# frozen_string_literal: true

module Renderer
  module Text
    # The day's narrative notes (per-waypoint .notes[locale]), flowed
    # across NARRATIVE_COLUMNS columns, with a small hand-rolled markdown
    # handler -- not a full CommonMark parser (no nested lists, tables,
    # blockquotes, or code blocks), but covers what real day-plan
    # narrative notes actually use: headings, paragraphs, flat
    # bullet/numbered lists, bold, italic, and links.
    class Narrative
      NARRATIVE_COLUMNS = 2

      def initialize(route:, locale:)
        @route = route
        @locale = locale
      end

      def draw(pdf, top, x:, width:)
        notes = waypoint_notes
        return if notes.blank?

        area = pdf.bounds

        # Shares the current page with the left column (surfaces/budget/
        # stops) rather than starting its own page. If the narrative
        # overflows, Prawn's column_box adds a page but reapplies this
        # exact same width/position to it -- continuation pages keep this
        # right-two-thirds width rather than expanding to the full page.
        pdf.column_box([x, top], columns: NARRATIVE_COLUMNS, width: width, height: top - area.bottom) do
          pdf.font_size(9) do
            notes.each_with_index do |note, i|
              render_note(pdf, note)
              pdf.move_down(8) unless i == notes.size - 1
            end
          end
        end
      end

      private

      def waypoint_notes
        @route.waypoints.order(:sequence).filter_map do |wp|
          wp.notes&.dig(@locale).presence
        end
      end

      # Converts markdown into Prawn's own inline tag syntax
      # (inline_format: true) rather than manually building formatted_text
      # fragment arrays -- handles overlapping styles (e.g. a link inside
      # bold text) far more cleanly.
      def render_note(pdf, text)
        split_into_blocks(text).each do |block|
          case block[:type]
          when :heading
            size = { 1 => 13, 2 => 11, 3 => 10 }[block[:level]] || 10
            pdf.text(to_inline_tags(block[:text]), inline_format: true, size: size, style: :bold)
            pdf.move_down(4)
          when :list_item
            pdf.indent(10) do
              pdf.text("\u2022  #{to_inline_tags(block[:text])}", inline_format: true)
            end
          when :paragraph
            pdf.text(to_inline_tags(block[:text]), inline_format: true)
            pdf.move_down(6)
          end
        end
      end

      # Splits raw markdown into a flat list of block-level elements.
      # Wrapped (soft-broken) lines belonging to the same paragraph are
      # merged back into one block; blank lines separate paragraphs.
      def split_into_blocks(text)
        text.split("\n").each_with_object([]) do |line, blocks|
          stripped = line.strip
          next if stripped.empty?

          case stripped
          when /^(\#{1,6})\s+(.*)/
            blocks << { type: :heading, level: ::Regexp.last_match(1).length, text: ::Regexp.last_match(2) }
          when /^[-*]\s+(.*)/
            blocks << { type: :list_item, text: ::Regexp.last_match(1) }
          when /^\d+\.\s+(.*)/
            blocks << { type: :list_item, text: ::Regexp.last_match(1) }
          else
            if blocks.last && blocks.last[:type] == :paragraph
              blocks.last[:text] += " #{stripped}"
            else
              blocks << { type: :paragraph, text: stripped }
            end
          end
        end
      end

      # Escapes any literal <, >, & in the source text FIRST, so real note
      # content can't be misinterpreted as (or break) Prawn's own tag
      # parsing.
      def to_inline_tags(text)
        text = escape_for_inline_format(text)
        text
          .gsub(/\*\*(.+?)\*\*/, '<b>\1</b>')
          .gsub(/__(.+?)__/, '<b>\1</b>')
          .gsub(/(?<!\*)\*(?!\*)(.+?)(?<!\*)\*(?!\*)/, '<i>\1</i>')
          .gsub(/(?<!_)_(?!_)(.+?)(?<!_)_(?!_)/, '<i>\1</i>')
          .gsub(/\[([^\]]+)\]\(([^)]+)\)/, '<link href="\2">\1</link>')
      end

      # Escapes only what Prawn's inline_format tag parser could actually
      # misinterpret (&, <, >). Deliberately NOT using CGI.escapeHTML here:
      # it also escapes plain quote characters into &quot;/&#39;, and since
      # inline_format isn't a full HTML parser, those entities never get
      # decoded back -- they'd leak into the rendered PDF as literal text.
      def escape_for_inline_format(text)
        text.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;')
      end
    end
  end
end
