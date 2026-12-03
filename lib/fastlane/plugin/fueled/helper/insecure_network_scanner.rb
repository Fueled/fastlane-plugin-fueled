require 'find'
require 'strscan'
require 'yaml'
require 'rexml/document'
require 'cfpropertylist'

module Fastlane
  module Helper
    # Finds code and settings that turn off TLS certificate checks or App Transport Security.
    #
    # Config files (plist, network security config, XcodeGen YAML) are parsed, not pattern matched.
    # Source files have their comments and string contents blanked first, and code that only runs in
    # debug or tests is skipped, so the patterns only ever see code that ships.
    #
    # Any custom trust code is reported, even one that looks safe: a pattern can't tell a real check
    # from a broken one. Code that is fine on purpose is marked with ALLOW_MARKER in a comment.
    class InsecureNetworkScanner
      ALLOW_MARKER = 'insecure-network:allow'.freeze

      DEFAULT_EXCLUDED_DIRS = %w[
        .git .claude .build .dart_tool .gradle .idea .swiftpm build DerivedData Pods Carthage node_modules vendor
      ].freeze

      # Never in a release build: Android debug and test source sets, iOS test targets, Flutter tests.
      NOT_SHIPPED_PATH = %r{
        /src/(?:debug|test|androidTest)[A-Za-z]*/ |
        /[A-Za-z0-9_]*Tests/ |
        /(?:test|integration_test|test_driver)/
      }x.freeze

      SOURCE_LANGUAGES = {
        '.swift' => :swift, '.m' => :objc, '.mm' => :objc, '.h' => :objc,
        '.kt' => :kotlin, '.kts' => :kotlin, '.java' => :java, '.dart' => :dart
      }.freeze

      ATS_MESSAGE = 'NSAllowsArbitraryLoads turns off App Transport Security. Allow one domain with NSExceptionDomains instead.'.freeze

      # Checked on source with comments and strings blanked. `within`: only inside blocks that start with it.
      SOURCE_RULES = [
        {
          id: 'ios-custom-server-trust',
          languages: %i[swift objc],
          pattern: /
            \bURLCredential\s*(?:\.init)?\s*\(\s*trust\s*: |
            \bcredentialForTrust\s*: |
            \binitWithTrust\s*: |
            \bDisabled(?:Trust)?Evaluator\b
          /x,
          message: 'Custom server trust: the app answers the certificate check itself. Use .performDefaultHandling, or pin with NSPinnedDomains.'
        },
        {
          id: 'dart-bad-certificate-callback',
          languages: %i[dart],
          pattern: /\b(?:badCertificateCallback|onBadCertificate)\s*(?:=(?![=>])|:)(?!\s*null\b)/,
          message: 'badCertificateCallback / onBadCertificate replaces the certificate check. Use cupertino_http / cronet_http instead.'
        },
        {
          id: 'android-custom-trust-manager',
          languages: %i[kotlin java],
          pattern: /
            \bfun\s+checkServerTrusted\b |
            \bvoid\s+checkServerTrusted\b |
            (?<!\w)(?<!val\s)(?<!var\s)trustManager\s*=(?!=)
          /x,
          message: 'Custom TrustManager: the app does the certificate check itself. Use the system one, or pin with <pin-set>.'
        },
        {
          id: 'android-custom-hostname-verifier',
          languages: %i[kotlin java],
          pattern: /
            \.hostnameVerifier\s*[({] |
            \bset(?:Default)?HostnameVerifier\s*\( |
            (?<!\w)(?<!val\s)(?<!var\s)hostnameVerifier\s*=(?!=) |
            \bHostnameVerifier\s*\{ |
            \bobject\s*:\s*HostnameVerifier\b |
            \bimplements\s+[\w\s.,<>]*\bHostnameVerifier\b |
            \bALLOW_ALL_HOSTNAME_VERIFIER\b |
            \bNoopHostnameVerifier\b
          /x,
          message: 'Custom HostnameVerifier: the app decides which server names to accept. Use the default one.'
        },
        {
          id: 'android-insecure-host',
          languages: %i[kotlin java],
          pattern: /\baddInsecureHost\s*\(/,
          message: 'addInsecureHost turns off certificate checks for that host.'
        },
        {
          id: 'android-webview-ssl-proceed',
          languages: %i[kotlin java],
          # Only inside the handler: `{ ... }`, or a Kotlin expression body `= ...` up to the end of the line.
          within: /\bonReceivedSslError\s*\([^)]*\)[^{=;\n]*\s*([{=])/,
          pattern: /\.proceed\s*\(\s*\)/,
          message: 'Calling proceed() in onReceivedSslError loads the page despite a bad certificate. Call cancel().'
        },
        {
          id: 'ats-arbitrary-loads',
          languages: %i[swift],
          keep_strings: true, # Tuist manifests: "NSAllowsArbitraryLoads": true
          pattern: /"NSAllowsArbitraryLoads"\s*:\s*(?:\.boolean\s*\(\s*)?true\b/,
          message: ATS_MESSAGE
        }
      ].freeze

      # Code inside these blocks only runs in debug builds.
      DEBUG_BLOCK_CONDITIONS = {
        kotlin: /\bif\s*\(\s*BuildConfig\.DEBUG\s*\)\s*\{/,
        java: /\bif\s*\(\s*BuildConfig\.DEBUG\s*\)\s*\{/,
        dart: /\bif\s*\(\s*(?:kDebugMode|!\s*kReleaseMode)\s*\)\s*\{/
      }.freeze

      Finding = Struct.new(:file, :line, :rule, :message, keyword_init: true) do
        def to_s
          "#{file}:#{line} [#{rule}] #{message}"
        end
      end

      attr_reader :scanned_files

      def initialize(root, excluded_dirs: DEFAULT_EXCLUDED_DIRS)
        @root = File.expand_path(root)
        @excluded_dirs = excluded_dirs
        @scanned_files = 0
      end

      def scan
        findings = []
        each_file do |path, relative|
          found = scan_file(path, relative)
          next if found.nil?

          @scanned_files += 1
          findings.concat(found)
        end
        # One report per rule and line, even when several patterns match it.
        findings.uniq { |f| [f.file, f.line, f.rule] }.sort_by { |f| [f.file, f.line, f.rule] }
      end

      # Returns nil when the file is not one we check.
      def scan_file(path, relative)
        ext = File.extname(path)
        return nil if NOT_SHIPPED_PATH.match?("/#{relative}")

        if SOURCE_LANGUAGES.key?(ext)
          scan_source(read_text(path), SOURCE_LANGUAGES[ext], relative)
        elsif ext == '.plist'
          scan_plist(path, relative)
        elsif ext == '.xml'
          text = read_text(path)
          text.include?('network-security-config') ? scan_network_security_config(text, relative) : nil
        elsif %w[.yml .yaml].include?(ext)
          text = read_text(path)
          text.include?('NSAllowsArbitraryLoads') ? scan_yaml(text, relative) : nil
        end
      end

      def scan_source(text, language, relative)
        text = text.b
        lines = text.lines
        stripped = {
          true => self.class.blank_comments(text, language, keep_strings: true),
          false => self.class.blank_comments(text, language, keep_strings: false)
        }
        # Comments blanked, strings kept: the allow marker only counts when it's in a comment.
        code_lines = stripped[true].lines
        stripped.transform_values! { |t| self.class.blank_debug_code(t, language) }

        SOURCE_RULES.each_with_object([]) do |rule, found|
          next unless rule[:languages].include?(language)

          code = stripped[rule.fetch(:keep_strings, false)]
          ranges = rule[:within] && self.class.block_ranges(code, rule[:within])

          code.to_enum(:scan, rule[:pattern]).each do
            offset = Regexp.last_match.begin(0)
            next if ranges && ranges.none? { |range| range.cover?(offset) }

            line = self.class.line_at(code, offset)
            next if allowed?(lines, code_lines, line)

            found << Finding.new(file: relative, line: line, rule: rule[:id], message: rule[:message])
          end
        end
      end

      def scan_plist(path, relative)
        data = parse_plist(path)
        return scan_plist_text(read_text(path), relative) if data == :unreadable
        return [] unless data.kind_of?(Hash) && truthy?(data.dig('NSAppTransportSecurity', 'NSAllowsArbitraryLoads'))

        text = File.binread(path).start_with?('bplist') ? '' : read_text(path)
        line = line_of(text, %r{<key>\s*NSAllowsArbitraryLoads\s*</key>}) || 1
        return [] if allowed?(text.lines, self.class.blank_xml_comments(text).lines, line)

        [Finding.new(file: relative, line: line, rule: 'ats-arbitrary-loads', message: ATS_MESSAGE)]
      end

      # Used only when the plist can't be parsed (e.g. a template with placeholders).
      def scan_plist_text(text, relative)
        code = self.class.blank_xml_comments(text)
        pattern = %r{<key>\s*NSAllowsArbitraryLoads\s*</key>\s*(?:<true\s*/>|<string>\s*(?:YES|true|1)\s*</string>|<integer>\s*1\s*</integer>)}i
        code.to_enum(:scan, pattern).map do
          line = self.class.line_at(code, Regexp.last_match.begin(0))
          next if allowed?(text.lines, code.lines, line)

          Finding.new(file: relative, line: line, rule: 'ats-arbitrary-loads', message: ATS_MESSAGE)
        end.compact
      end

      def scan_network_security_config(text, relative)
        document = parse_xml(text)
        return scan_network_security_config_text(text, relative) if document.nil?
        return nil unless document.root&.name == 'network-security-config'

        user_certificates = []
        document.root.each_recursive do |element|
          next unless element.name == 'certificates' && element.attributes['src'].to_s.strip.casecmp?('user')

          user_certificates << !inside?(element, 'debug-overrides')
        end

        # Elements and their text come in the same order, so the n-th element is the n-th match.
        code = self.class.blank_xml_comments(text)
        offsets = code.to_enum(:scan, /<certificates\b[^>]*\bsrc\s*=\s*["']\s*user\s*["']/i).map { Regexp.last_match.begin(0) }

        user_certificates.each_with_index.map do |outside_debug, index|
          next unless outside_debug

          line = offsets[index] ? self.class.line_at(code, offsets[index]) : 1
          next if allowed?(text.lines, code.lines, line)

          Finding.new(
            file: relative, line: line, rule: 'android-user-certificates-in-release',
            message: 'User-installed certificates are trusted outside <debug-overrides>.'
          )
        end.compact
      end

      # Used only when the XML can't be parsed.
      def scan_network_security_config_text(text, relative)
        uncommented = self.class.blank_xml_comments(text)
        code = uncommented.gsub(%r{<debug-overrides\b.*?</debug-overrides>}m) { |m| self.class.blank(m) }
        code.to_enum(:scan, /<certificates\b[^>]*\bsrc\s*=\s*["']\s*user\s*["']/i).map do
          line = self.class.line_at(code, Regexp.last_match.begin(0))
          next if allowed?(text.lines, uncommented.lines, line)

          Finding.new(
            file: relative, line: line, rule: 'android-user-certificates-in-release',
            message: 'User-installed certificates are trusted outside <debug-overrides>.'
          )
        end.compact
      end

      # XcodeGen project.yml: info.properties.NSAppTransportSecurity.NSAllowsArbitraryLoads
      def scan_yaml(text, relative)
        data = parse_yaml(text)
        return [] unless yaml_allows_arbitrary_loads?(data)

        line = line_of(text, /\bNSAllowsArbitraryLoads\s*:/) || 1
        return [] if yaml_allowed?(text, line)

        [Finding.new(file: relative, line: line, rule: 'ats-arbitrary-loads', message: ATS_MESSAGE)]
      end

      # YAML comments are hard to find by hand (quotes, block scalars), so ask the parser where every
      # scalar (key or value, duplicates included) is: the marker counts only when it's outside all of them.
      # Without positions (Psych < 3.1, Ruby 2.5) the marker is never honored in YAML.
      def yaml_allowed?(text, line)
        spans = yaml_scalar_spans(text)
        return false if spans.nil?

        lines = text.lines
        [line - 1, line - 2].any? do |i|
          next false if i.negative?

          marker_columns(lines[i].to_s).any? do |column|
            spans.none? { |span| ([i, column] <=> span[0, 2]) >= 0 && ([i, column] <=> span[2, 2]).negative? }
          end
        end
      end

      def yaml_scalar_spans(text)
        return nil unless Gem::Version.new(Psych::VERSION) >= Gem::Version.new('3.1')

        Psych.parse_stream(text).each
             .select { |node| node.kind_of?(Psych::Nodes::Scalar) }
             .map { |node| [node.start_line, node.start_column, node.end_line, node.end_column] }
      rescue StandardError
        nil
      end

      def marker_columns(line)
        columns = []
        index = line.index(ALLOW_MARKER)
        while index
          columns << index
          index = line.index(ALLOW_MARKER, index + 1)
        end
        columns
      end

      # Replaces comments (and string contents unless keep_strings) with spaces.
      # Newlines are kept and each byte becomes one space, so offsets and line numbers stay the same.
      # One pass over the bytes: every pattern is ASCII, so this is safe for any UTF-8 source.
      def self.blank_comments(text, language, keep_strings:)
        nested = %i[swift kotlin dart].include?(language)
        quotes = STRING_QUOTES.fetch(language, STRING_QUOTES[:default])
        plain = language == :swift ? %r{[^/"]+} : %r{[^/"']+}
        scanner = StringScanner.new(text.b)
        out = String.new(capacity: text.bytesize, encoding: Encoding::BINARY)

        until scanner.eos?
          if scanner.scan(plain)
            out << scanner.matched
          elsif scanner.scan(%r{//[^\n]*})
            out << blank(scanner.matched)
          elsif scanner.check(%r{/\*})
            out << blank(scan_block_comment(scanner, nested))
          elsif (quote = scanner.scan(quotes))
            body, closing = scan_string_body(scanner, quote)
            out << quote << (keep_strings ? body : blank(body)) << closing
          else
            out << scanner.getch
          end
        end
        out
      end

      STRING_QUOTES = {
        swift: /"""|"/,
        dart: /"""|'''|"|'/,
        default: /"""|"|'/
      }.freeze

      # Reads a block comment. Swift, Kotlin and Dart block comments nest; Java and C ones don't.
      def self.scan_block_comment(scanner, nested)
        comment = scanner.scan(%r{/\*}).dup
        depth = 1
        until depth.zero? || scanner.eos?
          if nested && scanner.scan(%r{/\*})
            depth += 1
          elsif scanner.scan(%r{\*/})
            depth -= 1
          else
            scanner.scan(%r{[^/*]+|.}m)
          end
          comment << scanner.matched
        end
        comment
      end

      # Reads a string body and its closing quote. A one-line string also ends at a newline.
      def self.scan_string_body(scanner, quote)
        if quote.length == 3
          body = scanner.scan_until(/(?=#{Regexp.escape(quote)})/) || scanner.rest.tap { scanner.terminate }
          return [body, scanner.scan(/#{Regexp.escape(quote)}/).to_s]
        end

        q = Regexp.escape(quote)
        body = scanner.scan(/(?:\\.|[^#{q}\\\n])*/m).to_s
        [body, scanner.scan(/#{q}/).to_s]
      end

      # Blanks code that only runs in debug builds: #if DEBUG in Swift and Objective-C,
      # if (BuildConfig.DEBUG) { } in Kotlin and Java, if (kDebugMode) { } in Dart.
      def self.blank_debug_code(text, language)
        if %i[swift objc].include?(language)
          blank_debug_directives(text)
        elsif DEBUG_BLOCK_CONDITIONS.key?(language)
          blank_debug_blocks(text, DEBUG_BLOCK_CONDITIONS[language])
        else
          text
        end
      end

      def self.blank_debug_directives(text)
        stack = [] # each entry: { negated:, debug_branch: }
        text.lines.map do |line|
          directive = line.strip
          in_debug = stack.any? { |s| s[:debug_branch] }

          case directive
          when /\A#\s*(?:if\s+DEBUG|ifdef\s+DEBUG)\b/
            stack.push(negated: false, debug_branch: true)
          when /\A#\s*(?:if\s+!\s*DEBUG|ifndef\s+DEBUG)\b/
            stack.push(negated: true, debug_branch: false)
          when /\A#\s*if(?:def|ndef)?\b/
            stack.push(negated: false, debug_branch: false, other: true)
          when /\A#\s*(?:else|elif|elseif)\b/
            top = stack.last
            top[:debug_branch] = top[:negated] && directive.match?(/\A#\s*else\b/) if top && !top[:other]
          when /\A#\s*endif\b/
            stack.pop
          end

          in_debug || stack.any? { |s| s[:debug_branch] } ? blank(line) : line
        end.join
      end

      def self.blank_debug_blocks(text, condition)
        out = text.dup
        text.to_enum(:scan, condition).each do
          open = Regexp.last_match.end(0) - 1
          close = matching_brace(text, open)
          out[open...close] = blank(text[open...close]) if close
        end
        out
      end

      def self.matching_brace(text, open)
        scanner = StringScanner.new(text)
        scanner.pos = open
        depth = 0
        while scanner.scan_until(/[{}]/)
          depth += scanner.matched == '{' ? 1 : -1
          return scanner.pos if depth.zero?
        end
        nil
      end

      def self.blank_xml_comments(text)
        text.gsub(/<!--.*?-->/m) { |m| blank(m) }
      end

      # Offsets covered by each block that starts with `opener`: up to the matching `}` when the
      # opener ends with `{`, or the whole expression when it ends with `=` (Kotlin expression body).
      def self.block_ranges(code, opener)
        code.to_enum(:scan, opener).map do
          match = Regexp.last_match
          start = match.end(0) - 1
          stop = match[1] == '{' ? matching_brace(code, start) : expression_body_end(code, match.begin(0), start)
          stop && (start...stop)
        end.compact
      end

      # Lines that start something new: a declaration, an annotation, or a closing brace.
      DECLARATION_START = /\A[ \t]*(?:\}|@|(?:(?:private|protected|internal|public|override|open|final|abstract|suspend|inline|operator|infix|tailrec|external|data|sealed|enum|inner|lateinit|const)\s+)*(?:fun|val|var|class|object|interface|init|companion|typealias)\b)/.freeze

      # A Kotlin expression body can go over several lines, even at the declaration's indentation.
      # It ends before the next line, indented no deeper than the declaration, that starts something new.
      # When unsure it runs on: a range too long can only add a report, never hide one.
      def self.expression_body_end(code, declaration, start)
        line_start = (code.rindex("\n", declaration) || -1) + 1
        indent = code[line_start...declaration][/\A[ \t]*/].length
        position = code.index("\n", start)
        while position
          next_line = position + 1
          text = code[next_line...(code.index("\n", next_line) || code.length)]
          return next_line if text[/\A[ \t]*/].length <= indent && DECLARATION_START.match?(text)

          position = code.index("\n", next_line)
        end
        code.length
      end

      def self.blank(string)
        string.gsub(/[^\n]/, ' ')
      end

      def self.line_at(text, offset)
        text[0...offset].count("\n") + 1
      end

      private

      def parse_plist(path)
        CFPropertyList.native_types(CFPropertyList::List.new(file: path).value)
      rescue StandardError
        :unreadable
      end

      def parse_xml(text)
        REXML::Document.new(text)
      rescue REXML::ParseException
        nil
      end

      def parse_yaml(text)
        # Psych < 3.1 (Ruby 2.5) only takes positional arguments.
        if Gem::Version.new(Psych::VERSION) >= Gem::Version.new("3.1")
          YAML.safe_load(text, aliases: true)
        else
          YAML.safe_load(text, [], [], true)
        end
      rescue StandardError
        nil
      end

      def each_file
        Find.find(@root) do |path|
          if File.directory?(path)
            Find.prune if path != @root && @excluded_dirs.include?(File.basename(path))
            next
          end
          yield(path, path.delete_prefix("#{@root}/"))
        end
      end

      def inside?(element, name)
        parent = element.parent
        while parent.kind_of?(REXML::Element)
          return true if parent.name == name

          parent = parent.parent
        end
        false
      end

      def read_text(path)
        File.binread(path).force_encoding(Encoding::UTF_8).scrub
      end

      def line_of(text, pattern)
        offset = text =~ pattern
        offset && self.class.line_at(text, offset)
      end

      # The marker, in a comment on the reported line or the line above. `code_lines` has the comments
      # blanked, so a marker that is still there is in code or a string, and doesn't count.
      def allowed?(lines, code_lines, line)
        [line - 1, line - 2].any? do |i|
          i >= 0 && lines[i].to_s.include?(ALLOW_MARKER) && !code_lines[i].to_s.include?(ALLOW_MARKER)
        end
      end

      def truthy?(value)
        value == true || value == 1 || %w[yes true 1].include?(value.to_s.strip.downcase)
      end

      def yaml_allows_arbitrary_loads?(node)
        case node
        when Hash
          ats = node['NSAppTransportSecurity']
          return true if ats.kind_of?(Hash) && truthy?(ats['NSAllowsArbitraryLoads'])

          node.values.any? { |v| yaml_allows_arbitrary_loads?(v) }
        when Array
          node.any? { |v| yaml_allows_arbitrary_loads?(v) }
        else
          false
        end
      end
    end
  end
end
