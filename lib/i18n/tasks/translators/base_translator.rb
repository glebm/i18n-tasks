# frozen_string_literal: true

require "i18n/tasks/data/language_names"

module I18n::Tasks
  module Translators
    class BaseTranslator
      include ::I18n::Tasks::Logging

      # @param [I18n::Tasks::BaseTask] i18n_tasks
      def initialize(i18n_tasks)
        @i18n_tasks = i18n_tasks
      end

      # @param [I18n::Tasks::Tree::Siblings] forest to translate to the locales of its root nodes
      # @param [String] from locale
      # @return [I18n::Tasks::Tree::Siblings] translated forest
      #   The leaves keep their keys and data: a blank segment (`nested.""`) or a dot in a segment (`"a.b"`) stays as it
      #   is, rather than being split on the dots of its full key. `forest` is not changed.
      def translate_forest(forest, from)
        forest.inject @i18n_tasks.empty_forest do |result, root|
          # The same dotted keys as before go to the backends (`html_key?` and batching use them), but the translations
          # come back to the leaves themselves. `translate_pairs` passes the key String of each pair through, so it
          # finds its leaf even when two keys have the same dotted form (`"a.b"` and `a: {b: }`). A key that comes
          # back as another String is matched by value, unless two leaves have that dotted form: then neither is
          # translated, rather than one getting the other's translation.
          leaves = {}.compare_by_identity
          pairs = []
          root.key_paths do |path, node|
            key = path.to_s
            leaves[key] = node
            pairs << [key, node.value]
          end

          # The translators report the number of texts they were given, so count those, also inside arrays and hashes.
          @progress_bar = ProgressBar.create(total: to_values(pairs, {to: root.key}).size, format: "%a <%B> %e %c/%C (%p%%)")

          translated = translate_pairs(pairs, to: root.key, from: from)
          leaves_by_key = nil # only built if a backend returns a key as another String
          values = translated.each_with_object({}.compare_by_identity) do |(key, value), by_node|
            node = leaves[key] || (leaves_by_key ||= leaves_by_dotted_key(leaves))[key]
            by_node[node] = value if node
          end

          result.merge! translated_nodes([root], values)
        end
      end

      protected

      # @param leaves [Hash{String => Data::Tree::Node}] compared by identity
      # @return [Hash{String => Data::Tree::Node, nil}] by value, `nil` for a key that two leaves have
      def leaves_by_dotted_key(leaves)
        leaves.each_with_object({}) { |(key, node), by_key| by_key[key] = by_key.key?(key) ? nil : node }
      end

      # @param nodes [Enumerable<Data::Tree::Node>]
      # @param values [Hash{Data::Tree::Node => Object}] by leaf, compared by identity
      # @return [Data::Tree::Siblings] copies of the leaves in `values`, with their new values, and of their ancestors
      def translated_nodes(nodes, values, parent: nil)
        tree = Data::Tree::Siblings.new(parent: parent)
        nodes.each do |node|
          if node.children
            copy = node.derive(parent: parent, children: nil)
            children = translated_nodes(node.children, values, parent: copy)
            next if children.empty?

            copy.children = children
            tree.append! [copy]
          elsif values.key?(node)
            tree.append! [node.derive(parent: parent, value: values[node])]
          end
        end
        tree
      end

      # @param [Array<[String, Object]>] list of key-value pairs
      # @return [Array<[String, Object]>] translated list. Each pair keeps the key String it was given, as is:
      #   {#translate_forest} finds the leaf of a translation by it.
      def translate_pairs(list, opts)
        return [] if list.empty?

        opts = opts.dup
        key_pos = list.each_with_index.inject({}) { |idx, ((k, _v), i)| idx.update(k => i) }
        # copy reference keys as is, instead of translating
        reference_key_vals = list.select { |_k, v| v.is_a? Symbol } || []
        list -= reference_key_vals
        result = list.group_by { |k_v| @i18n_tasks.html_key? k_v[0], opts[:from] }.flat_map do |is_html, list_slice|
          slice_options = opts.merge(is_html ? options_for_html : options_for_plain)
          translation_batches(list_slice, slice_options).flat_map do |batch|
            fetch_translations(batch, slice_options)
          rescue => e
            warn "Translation batch failed: #{e.message} - skipping batch"
            []
          end
        end
        result.concat(reference_key_vals)
        result.sort! { |a, b| key_pos[a[0]] <=> key_pos[b[0]] }
        result
      end

      # @param [Array<[String, Object]>] list of key-value pairs
      # @return [Array<[String, Object]>] translated list
      def fetch_translations(list, opts)
        options = options_for_translate_values(**opts)
        values = to_values(list, options)
        translated_values = translate_values(values, **options)
        if translated_values.size != values.size
          fail CommandError, "Expected #{values.size} translations, got #{translated_values.size}"
        end

        from_values(list, translated_values, options).tap do |result|
          fail CommandError, no_results_error_message if result.blank?
        end
      end

      # @param [Array<[String, Object]>] list of key-value pairs
      # @return [Array<String>] values for translation extracted from list
      def to_values(list, opts)
        list.map { |l| dump_value(l[1], opts) }.flatten.compact
      end

      # For a backend that uses the keys as context: its {#to_values} can build on this.
      # @param [Array<[String, Object]>] list of key-value pairs
      # @return [Array<[String, String]>] the key, without the locale, and the text of each value that
      #   {BaseTranslator#to_values} extracts, in the same order. The texts of an array or hash value share its key.
      def texts_with_keys(list, opts)
        list.flat_map do |key, value|
          key_without_locale = key.delete_prefix("#{opts[:to]}.")
          [dump_value(value, opts)].flatten.compact.map { |text| [key_without_locale, text] }
        end
      end

      # @param [Array<[String, Object]>] list
      # @param [Array<String>] translated_values
      # @return [Array<[String, Object]>] translated key-value pairs
      def from_values(list, translated_values, opts)
        keys = list.map(&:first)
        untranslated_values = list.map(&:last)
        keys.zip parse_value(untranslated_values, translated_values.to_enum, opts)
      end

      # Prepare value for translation.
      # @return [String, Array<String, nil>, nil] value for Google Translate or nil for non-string values
      def dump_value(value, opts)
        case value
        when Array
          # dump recursively
          value.map { |v| dump_value(v, opts) }
        when Hash
          # dump recursively
          value.values.map { |v| dump_value(v, opts) }
        when String
          value = CGI.escapeHTML(value) if opts[:html_escape]
          replace_interpolations value unless value.empty?
        end
      end

      # Parse translated value from the each_translated enumerator
      # @param [Object] untranslated
      # @param [Enumerator] each_translated
      # @return [Object] final translated value
      def parse_value(untranslated, each_translated, opts)
        case untranslated
        when Array
          # implode array
          untranslated.map { |from| parse_value(from, each_translated, opts) }
        when Hash
          # implode hash
          untranslated.transform_values { |value| parse_value(value, each_translated, opts) }
        when String
          if untranslated.empty?
            untranslated
          else
            value = each_translated.next
            value = CGI.unescapeHTML(value) if opts[:html_escape]
            restore_interpolations(untranslated, value)
          end
        else
          untranslated
        end
      end

      INTERPOLATION_KEY_RE = /%\{[^}]+}/

      # @param [String] value
      # @return [String] 'hello, %{name}' => 'hello, <round-trippable string>'
      def replace_interpolations(value)
        i = -1
        value.gsub INTERPOLATION_KEY_RE do
          i += 1
          "X__#{i}"
        end
      end

      # @param [String] untranslated
      # @param [String] translated
      # @return [String] 'hello, <round-trippable string>' => 'hello, %{name}'
      def restore_interpolations(untranslated, translated)
        return translated if !INTERPOLATION_KEY_RE.match?(untranslated)

        values = untranslated.scan(INTERPOLATION_KEY_RE)
        translated.gsub(/X__(\d+)/) do |m|
          values[$1.to_i]
        end
      rescue => e
        raise_interpolation_error(untranslated, translated, e)
      end

      def raise_interpolation_error(untranslated, translated, e)
        fail CommandError.new(e, <<~TEXT.strip)
          Error when restoring interpolations:
            original: "#{untranslated}"
            response: "#{translated}"
            error: #{e.message} (#{e.class.name})
        TEXT
      end

      # @param [Array<String>] list
      # @param [Hash] options
      # @return [Array<String>]
      # @abstract
      def translate_values(list, **options)
      end

      # @param [Hash] options
      # @return [Hash]
      # @abstract
      def options_for_translate_values(options)
      end

      # @return [Hash]
      # @abstract
      def options_for_html
      end

      # @return [Hash]
      # @abstract
      def options_for_plain
      end

      # @param [Array<[String, Object]>] list
      # @param [Hash] options
      # @return [Array<Array<[String, Object]>>]
      # @abstract
      def translation_batches(list, _options)
        [list]
      end

      # @return [String]
      # @abstract
      def no_results_error_message
      end
    end
  end
end
