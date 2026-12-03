require_relative '../helper/insecure_network_scanner'

module Fastlane
  module Actions
    # Fails when the code turns off TLS certificate checks or App Transport Security.
    class CheckInsecureNetworkAction < Action
      Scanner = Helper::InsecureNetworkScanner

      def self.run(params)
        root = File.expand_path(params[:path])
        UI.user_error!("Path not found: #{root}") unless File.directory?(root)

        scanner = Scanner.new(root, excluded_dirs: Scanner::DEFAULT_EXCLUDED_DIRS + Array(params[:exclude_dirs]))
        findings = scanner.scan
        UI.user_error!("No Swift, Objective-C, Kotlin, Java, Dart, plist, network security config or XcodeGen file found in #{root}") if scanner.scanned_files.zero?

        if findings.empty?
          UI.success("No insecure network code found in #{scanner.scanned_files} files ✅")
          return findings
        end

        findings.each { |finding| UI.error(finding.to_s) }
        UI.important("If one is needed on purpose (for example real pinning), add a comment with `#{Scanner::ALLOW_MARKER}` and the reason, on that line or the line above.")
        UI.build_failure!("Found #{findings.count} insecure network setting(s) 🚫")
      end

      #####################################################
      # @!group Documentation
      #####################################################

      def self.description
        'Fail when the code turns off TLS certificate checks or App Transport Security'
      end

      def self.details
        'Reports NSAllowsArbitraryLoads (Info.plist, XcodeGen, Tuist), custom server trust on iOS ' \
          '(URLCredential(trust:), Alamofire DisabledTrustEvaluator), badCertificateCallback / onBadCertificate in Dart, ' \
          'custom TrustManager / HostnameVerifier, addInsecureHost and WebView SSL proceed() on Android, and user ' \
          'certificates trusted outside <debug-overrides>. Comments, strings, debug-only code (#if DEBUG, ' \
          'if (BuildConfig.DEBUG) { }, if (kDebugMode) { }, src/debug) and tests are skipped. ' \
          "Add `#{Scanner::ALLOW_MARKER}` in a comment to allow one on purpose."
      end

      def self.available_options
        [
          FastlaneCore::ConfigItem.new(
            key: :path,
            env_name: 'INSECURE_NETWORK_CHECK_PATH',
            description: 'The folder to scan',
            type: String,
            optional: true,
            default_value: '.'
          ),
          FastlaneCore::ConfigItem.new(
            key: :exclude_dirs,
            env_name: 'INSECURE_NETWORK_CHECK_EXCLUDE_DIRS',
            description: "Extra folder names to skip, on top of #{Scanner::DEFAULT_EXCLUDED_DIRS.join(', ')}",
            type: Array,
            optional: true,
            default_value: []
          )
        ]
      end

      def self.return_value
        'The findings: file, line, rule and message'
      end

      def self.authors
        ['fueled']
      end

      def self.is_supported?(platform)
        true
      end
    end
  end
end
