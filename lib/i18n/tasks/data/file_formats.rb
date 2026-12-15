# frozen_string_literal: true

require "fileutils"
require "active_support/core_ext/file/atomic"

module I18n
  module Tasks
    module Data
      module FileFormats
        def self.included(base)
          base.extend ClassMethods
        end

        # @param existing_content [String, nil] the current text of the file, for adapters that keep its formatting
        #   (YAML `scalar_style: preserve`). Only passed by `write_tree` and `normalized?` to an `adapter_dump`
        #   that declares this keyword, so overrides of `adapter_dump(tree, format)` keep working.
        def adapter_dump(tree, format, existing_content: nil)
          adapter_op :dump, format, tree, dump_config(format, existing_content)
        end

        # @return [Hash]
        def adapter_parse(tree, format)
          adapter_op :parse, format, tree, read_config(format)
        end

        def adapter_op(op, format, tree, config)
          self.class.adapter_by_name(format).send(op, tree, config)
        rescue => e
          raise CommandError, "#{format} #{op} error: #{e.message}"
        end

        protected

        def write_config(format)
          (config[format] || {})[:write]
        end

        def dump_config(format, existing_content)
          config = write_config(format)
          return config unless existing_content && preserve_yaml_style?(format, config)

          config.merge(Adapter::YamlAdapter::EXISTING_CONTENT_OPTION => existing_content)
        end

        def dump_with_existing_content(tree, format, existing_content)
          if existing_content && adapter_dump_takes_existing_content?
            adapter_dump(tree, format, existing_content: existing_content)
          else
            adapter_dump(tree, format)
          end
        end

        def adapter_dump_takes_existing_content?
          method(:adapter_dump).parameters.any? { |type, name| %i[key keyreq].include?(type) && name == :existing_content }
        end

        def preserve_yaml_style?(format, config)
          self.class.adapter_by_name(format).equal?(Adapter::YamlAdapter) && Adapter::YamlAdapter.preserve_style?(config)
        end

        def read_config(format)
          (config[format] || {})[:read]
        end

        # @return [Hash]
        def load_file(path)
          adapter_parse read_file(path), self.class.adapter_name_for_path(path)
        rescue CommandError => e
          raise(e.class, "#{e.message} (file: #{path})")
        end

        # @return [String]
        def read_file(path)
          ::File.read(path, encoding: "UTF-8")
        end

        def write_tree(path, tree, sort = true)
          hash = tree.to_hash(sort)
          adapter = self.class.adapter_name_for_path(path)
          existing_content = read_file(path) if File.file?(path)
          content = dump_with_existing_content(hash, adapter, existing_content)
          # Ignore unchanged data
          return if content == existing_content

          ::FileUtils.mkpath(File.dirname(path))
          ::File.atomic_write(path) do |file|
            file.write(content)
          end
        end

        def normalized?(path, tree)
          return false unless File.file?(path)

          existing_content = read_file(path)
          existing_content == dump_with_existing_content(tree.to_hash(true), self.class.adapter_name_for_path(path),
            existing_content)
        end

        module ClassMethods
          # @param pattern [String] File.fnmatch pattern
          # @param adapter [responds to parse(string)->hash and dump(hash)->string]
          def register_adapter(name, pattern, adapter)
            (@fn_patterns ||= []) << [name, pattern, adapter]
          end

          def adapter_name_for_path(path)
            @fn_patterns.detect do |(_name, pattern, _adapter)|
              ::File.fnmatch(pattern, path)
            end.try(:first) || fail(
              CommandError, "Adapter not found for #{path}. Registered adapters: #{@fn_patterns.inspect}"
            )
          end

          def adapter_names
            @fn_patterns.map(&:first)
          end

          def adapter_by_name(name)
            name = name.to_s
            @fn_patterns.detect do |(adapter_name, _pattern, _adapter)|
              adapter_name.to_s == name
            end.try(:last) || fail(
              CommandError,
              "Adapter with name #{name.inspect} not found. Registered adapters: #{@fn_patterns.inspect}"
            )
          end
        end
      end
    end
  end
end
