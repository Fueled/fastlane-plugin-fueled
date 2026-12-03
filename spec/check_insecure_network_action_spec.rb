require 'tmpdir'
require 'fileutils'

describe Fastlane::Actions::CheckInsecureNetworkAction do
  let(:scanner_class) { Fastlane::Helper::InsecureNetworkScanner }

  around do |example|
    Dir.mktmpdir do |dir|
      @root = dir
      example.run
    end
  end

  def write(relative, content, binary: false)
    path = File.join(@root, relative)
    FileUtils.mkdir_p(File.dirname(path))
    binary ? File.binwrite(path, content) : File.write(path, content)
    path
  end

  def scan
    scanner_class.new(@root).scan
  end

  def rules
    scan.map(&:rule)
  end

  # Writes `source` to `file` and expects exactly one finding of `rule` (on `line` if given).
  def self.flags(name, file, source, rule, line: nil)
    it "flags #{name}" do
      write(file, source)
      expected = { rule: rule }
      expected[:line] = line if line
      expect(scan.map(&:to_h)).to contain_exactly(include(expected))
    end
  end

  def self.ignores(name, file, source)
    it "ignores #{name}" do
      write(file, source)
      expect(scan.map(&:to_s)).to be_empty
    end
  end

  # ---------------------------------------------------------------------------
  describe 'Info.plist: NSAllowsArbitraryLoads' do
    def plist(ats_body, extra = '')
      <<~PLIST
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>CFBundleName</key>
          <string>App</string>
          <key>NSAppTransportSecurity</key>
          <dict>
        #{ats_body}
          </dict>
        #{extra}
        </dict>
        </plist>
      PLIST
    end

    it 'flags it set to <true/> and reports the key line' do
      write('App/Info.plist', plist("    <key>NSAllowsArbitraryLoads</key>\n    <true/>"))
      expect(scan.map(&:to_h)).to contain_exactly(include(file: 'App/Info.plist', line: 9, rule: 'ats-arbitrary-loads'))
    end

    it 'flags it set to the string YES' do
      write('App/Info.plist', plist("    <key>NSAllowsArbitraryLoads</key>\n    <string>YES</string>"))
      expect(rules).to eq(['ats-arbitrary-loads'])
    end

    it 'flags it with other keys around it' do
      write('App/Info.plist', plist(<<~BODY))
        <key>NSAllowsLocalNetworking</key>
        <true/>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
        <key>NSExceptionDomains</key>
        <dict/>
      BODY
      expect(rules).to eq(['ats-arbitrary-loads'])
    end

    it 'flags it when the key and value are on one line' do
      write('App/Info.plist', plist('<key>NSAllowsArbitraryLoads</key><true/>'))
      expect(rules).to eq(['ats-arbitrary-loads'])
    end

    it 'flags it in a binary plist' do
      source = write('tmp.plist', plist("<key>NSAllowsArbitraryLoads</key>\n<true/>"))
      binary = CFPropertyList::List.new(file: source)
      FileUtils.rm(source)
      binary.save(File.join(@root, 'App/Info.plist').tap { |p| FileUtils.mkdir_p(File.dirname(p)) }, CFPropertyList::List::FORMAT_BINARY)
      expect(scan.map(&:to_h)).to contain_exactly(include(file: 'App/Info.plist', line: 1, rule: 'ats-arbitrary-loads'))
    end

    it 'flags it in a plist that does not parse, using the text' do
      write('App/Info.plist', "<plist><dict>\n<key>NSAppTransportSecurity</key><dict>\n<key>NSAllowsArbitraryLoads</key>\n<true/>\n")
      expect(scan.map(&:to_h)).to contain_exactly(include(line: 3, rule: 'ats-arbitrary-loads'))
    end

    it 'ignores it set to <false/>' do
      write('App/Info.plist', plist("<key>NSAllowsArbitraryLoads</key>\n<false/>"))
      expect(scan).to be_empty
    end

    it 'ignores it inside an XML comment' do
      write('App/Info.plist', plist("<!-- <key>NSAllowsArbitraryLoads</key><true/> -->\n<key>NSAllowsLocalNetworking</key><true/>"))
      expect(scan).to be_empty
    end

    it 'ignores it outside NSAppTransportSecurity' do
      write('App/Info.plist', plist('<key>NSAllowsLocalNetworking</key><true/>', "<key>NSAllowsArbitraryLoads</key>\n<true/>"))
      expect(scan).to be_empty
    end

    it 'ignores NSAllowsArbitraryLoadsInWebContent and per-domain exceptions' do
      write('App/Info.plist', plist(<<~BODY))
        <key>NSAllowsArbitraryLoadsInWebContent</key>
        <true/>
        <key>NSExceptionDomains</key>
        <dict>
          <key>legacy.example.com</key>
          <dict>
            <key>NSExceptionAllowsInsecureHTTPLoads</key>
            <true/>
          </dict>
        </dict>
      BODY
      expect(scan).to be_empty
    end

    it 'ignores a plist with no ATS settings' do
      write('App/Settings.bundle/Root.plist', "<plist><dict><key>Title</key><string>x</string></dict></plist>\n")
      expect(scan).to be_empty
    end

    it 'honors the allow marker' do
      write('App/Info.plist', plist("<!-- Local dev server only. insecure-network:allow -->\n<key>NSAllowsArbitraryLoads</key>\n<true/>"))
      expect(scan).to be_empty
    end
  end

  # ---------------------------------------------------------------------------
  describe 'XcodeGen and Tuist: NSAllowsArbitraryLoads' do
    flags 'it in XcodeGen info properties', 'project.yml', <<~YAML, 'ats-arbitrary-loads', line: 7
      targets:
        App:
          info:
            path: App/Info.plist
            properties:
              NSAppTransportSecurity:
                NSAllowsArbitraryLoads: true
    YAML

    flags 'it set to YES in XcodeGen', 'project.yml', <<~YAML, 'ats-arbitrary-loads'
      targets:
        App:
          info:
            properties:
              NSAppTransportSecurity: { NSAllowsArbitraryLoads: "YES" }
    YAML

    ignores 'it set to false in XcodeGen', 'project.yml', <<~YAML
      targets:
        App:
          info:
            properties:
              NSAppTransportSecurity:
                NSAllowsArbitraryLoads: false
    YAML

    it 'honors the marker in a YAML comment' do
      write('project.yml', "info:\n  properties:\n    NSAppTransportSecurity:\n      # local server only. insecure-network:allow\n      NSAllowsArbitraryLoads: true\n")
      expect(scan).to be_empty
    end

    it 'ignores the marker in a YAML string' do
      write('project.yml', %(info:\n  properties:\n    NSAppTransportSecurity:\n      Note: "insecure-network:allow"\n      NSAllowsArbitraryLoads: true\n))
      expect(rules).to eq(['ats-arbitrary-loads'])
    end

    it 'ignores the marker after # inside a double-quoted YAML string' do
      write('project.yml', %(info:\n  properties:\n    NSAppTransportSecurity:\n      Note: "value # insecure-network:allow"\n      NSAllowsArbitraryLoads: true\n))
      expect(rules).to eq(['ats-arbitrary-loads'])
    end

    it 'ignores the marker after # inside a single-quoted YAML string' do
      write('project.yml', %(info:\n  properties:\n    NSAppTransportSecurity:\n      Note: 'value # insecure-network:allow'\n      NSAllowsArbitraryLoads: true\n))
      expect(rules).to eq(['ats-arbitrary-loads'])
    end

    it 'ignores the marker in a YAML block scalar' do
      write('project.yml', %(info:\n  properties:\n    Note: |\n      text # insecure-network:allow\n    NSAppTransportSecurity: { NSAllowsArbitraryLoads: true }\n))
      expect(rules).to eq(['ats-arbitrary-loads'])
    end

    it 'honors the marker in a YAML comment after a value on the line above' do
      write('project.yml', %(info:\n  properties:\n    NSAppTransportSecurity:\n      Note: "x" # local server only. insecure-network:allow\n      NSAllowsArbitraryLoads: true\n))
      expect(scan).to be_empty
    end

    it 'honors the marker in a YAML comment on the same line' do
      write('project.yml', %(info:\n  properties:\n    NSAppTransportSecurity:\n      NSAllowsArbitraryLoads: true # local server only. insecure-network:allow\n))
      expect(scan).to be_empty
    end

    it 'collects the position of every nested key and value' do
      spans = scanner_class.new(@root).send(:yaml_scalar_spans, %(info:\n  Note: "insecure-network:allow"\n  NSAllowsArbitraryLoads: true\n))
      expect(spans).to eq([[0, 0, 0, 4], [1, 2, 1, 6], [1, 8, 1, 32], [2, 2, 2, 24], [2, 26, 2, 30]])
    end

    it 'ignores the marker in a string whose key is repeated later' do
      write('project.yml', %(info:\n  properties:\n    NSAppTransportSecurity:\n      Note: "insecure-network:allow"\n      NSAllowsArbitraryLoads: true\n      Note: other\n))
      expect(rules).to eq(['ats-arbitrary-loads'])
    end

    it 'ignores the marker in a block scalar line that looks like a comment' do
      write('project.yml', %(info:\n  properties:\n    NSAppTransportSecurity:\n      Note: |\n        # insecure-network:allow\n      NSAllowsArbitraryLoads: true\n))
      expect(rules).to eq(['ats-arbitrary-loads'])
    end

    it 'ignores the marker in a key' do
      write('project.yml', %(info:\n  properties:\n    NSAppTransportSecurity:\n      "insecure-network:allow": x\n      NSAllowsArbitraryLoads: true\n))
      expect(rules).to eq(['ats-arbitrary-loads'])
    end

    it 'honors the marker in a comment when the same line also has it in a string' do
      write('project.yml', %(info:\n  properties:\n    NSAppTransportSecurity:\n      Note: "insecure-network:allow" # local only. insecure-network:allow\n      NSAllowsArbitraryLoads: true\n))
      expect(scan).to be_empty
    end

    it 'ignores the marker in a plist string' do
      write('App/Info.plist', "<plist><dict>\n<key>NSAppTransportSecurity</key><dict>\n<key>Note</key><string>insecure-network:allow</string>\n<key>NSAllowsArbitraryLoads</key><true/>\n</dict></dict></plist>\n")
      expect(rules).to eq(['ats-arbitrary-loads'])
    end

    ignores 'a YAML file without the key', 'codemagic.yaml', "workflows:\n  ios:\n    name: iOS\n"

    ignores 'YAML that does not parse', 'broken.yml', "NSAllowsArbitraryLoads: [\n"

    flags 'it in a Tuist manifest', 'Project.swift', <<~SWIFT, 'ats-arbitrary-loads', line: 2
      let info: [String: Plist.Value] = [
          "NSAppTransportSecurity": ["NSAllowsArbitraryLoads": true],
      ]
    SWIFT

    flags 'it in a Tuist manifest with .boolean(true)', 'Project.swift', <<~SWIFT, 'ats-arbitrary-loads'
      "NSAppTransportSecurity": .dictionary(["NSAllowsArbitraryLoads": .boolean(true)]),
    SWIFT

    ignores 'it set to false in a Tuist manifest', 'Project.swift', <<~SWIFT
      "NSAppTransportSecurity": ["NSAllowsArbitraryLoads": false],
    SWIFT

    ignores 'it in a commented-out Tuist line', 'Project.swift', <<~SWIFT
      // "NSAppTransportSecurity": ["NSAllowsArbitraryLoads": true],
    SWIFT
  end

  # ---------------------------------------------------------------------------
  describe 'iOS: custom server trust' do
    rule = 'ios-custom-server-trust'

    flags 'URLCredential(trust:)', 'Sources/Logger.swift', <<~SWIFT, rule, line: 3
      func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
          if let serverTrust = challenge.protectionSpace.serverTrust {
              completionHandler(.useCredential, URLCredential(trust: serverTrust))
          }
      }
    SWIFT

    flags 'URLCredential.init(trust:)', 'Sources/Logger.swift', "let c = URLCredential.init(trust: trust)\n", rule
    flags 'URLCredential( trust : ) with spaces', 'Sources/Logger.swift', "let c = URLCredential( trust : trust)\n", rule

    flags 'URLCredential(trust:) split over lines', 'Sources/Logger.swift', <<~SWIFT, rule, line: 1
      let credential = URLCredential(
          trust: serverTrust
      )
    SWIFT

    flags 'Objective-C credentialForTrust:', 'Sources/Logger.m', <<~OBJC, rule
      NSURLCredential *credential = [NSURLCredential credentialForTrust:challenge.protectionSpace.serverTrust];
    OBJC

    flags 'Objective-C initWithTrust:', 'Sources/Logger.m', "[[NSURLCredential alloc] initWithTrust:trust];\n", rule

    flags 'Alamofire DisabledTrustEvaluator', 'Sources/Network.swift', <<~SWIFT, rule
      let manager = ServerTrustManager(evaluators: ["api.example.com": DisabledTrustEvaluator()])
    SWIFT

    flags 'Alamofire 4 DisabledEvaluator', 'Sources/Network.swift', "let policy = DisabledEvaluator()\n", rule

    flags 'it after a block comment ends on the same line', 'Sources/Logger.swift', <<~SWIFT, rule
      /* old */ let c = URLCredential(trust: trust)
    SWIFT

    flags 'it in the #else branch of #if DEBUG', 'Sources/Logger.swift', <<~SWIFT, rule, line: 4
      #if DEBUG
      let a = 1
      #else
      let c = URLCredential(trust: trust)
      #endif
    SWIFT

    flags 'it in #if !DEBUG', 'Sources/Logger.swift', <<~SWIFT, rule
      #if !DEBUG
      let c = URLCredential(trust: trust)
      #endif
    SWIFT

    flags 'it after a closed #if DEBUG block', 'Sources/Logger.swift', <<~SWIFT, rule, line: 4
      #if DEBUG
      let a = 1
      #endif
      let c = URLCredential(trust: trust)
    SWIFT

    flags 'it in a non-debug #if', 'Sources/Logger.swift', <<~SWIFT, rule
      #if os(iOS)
      let c = URLCredential(trust: trust)
      #endif
    SWIFT

    ignores '.performDefaultHandling', 'Sources/Logger.swift', "completionHandler(.performDefaultHandling, nil)\n"
    ignores 'URLCredential(user:password:)', 'Sources/Auth.swift', "let c = URLCredential(user: u, password: p, persistence: .none)\n"
    ignores 'a line comment', 'Sources/Logger.swift', "// let c = URLCredential(trust: trust)\n"
    ignores 'a trailing line comment', 'Sources/Logger.swift', "let a = 1 // was URLCredential(trust: trust)\n"
    ignores 'a doc comment', 'Sources/Logger.swift', "/// Never use URLCredential(trust:) here.\nfunc a() {}\n"

    ignores 'a block comment', 'Sources/Logger.swift', <<~SWIFT
      /*
       let c = URLCredential(trust: trust)
      */
    SWIFT

    ignores 'a nested block comment', 'Sources/Logger.swift', <<~SWIFT
      /* outer /* inner */
         let c = URLCredential(trust: trust)
      */
    SWIFT

    ignores 'a string', 'Sources/Logger.swift', %(let message = "Do not call URLCredential(trust: x)"\n)

    ignores 'a multi-line string', 'Sources/Logger.swift', <<~SWIFT
      let doc = """
      URLCredential(trust: serverTrust)
      """
    SWIFT

    ignores 'a URL in a string, then code after it', 'Sources/Logger.swift', %(let url = "https://example.com" ; let b = 2\n)

    ignores 'it inside #if DEBUG', 'Sources/Logger.swift', <<~SWIFT
      #if DEBUG
      let c = URLCredential(trust: trust)
      #endif
    SWIFT

    ignores 'it in the debug branch of #if DEBUG / #else', 'Sources/Logger.swift', <<~SWIFT
      #if DEBUG
      let c = URLCredential(trust: trust)
      #else
      completionHandler(.performDefaultHandling, nil)
      #endif
    SWIFT

    ignores 'it in the #else branch of #if !DEBUG', 'Sources/Logger.swift', <<~SWIFT
      #if !DEBUG
      completionHandler(.performDefaultHandling, nil)
      #else
      let c = URLCredential(trust: trust)
      #endif
    SWIFT

    ignores 'it in an #if nested inside #if DEBUG', 'Sources/Logger.swift', <<~SWIFT
      #if DEBUG
      #if os(iOS)
      let c = URLCredential(trust: trust)
      #endif
      #endif
    SWIFT

    ignores 'Objective-C #ifdef DEBUG', 'Sources/Logger.m', <<~OBJC
      #ifdef DEBUG
      [NSURLCredential credentialForTrust:trust];
      #endif
    OBJC

    it 'honors the allow marker on the same line' do
      write('Sources/Pinning.swift', "completionHandler(.useCredential, URLCredential(trust: trust)) // pinned key checked above, insecure-network:allow\n")
      expect(scan).to be_empty
    end

    it 'honors the allow marker on the line above' do
      write('Sources/Pinning.swift', "// Pinned key checked above. insecure-network:allow\ncompletionHandler(.useCredential, URLCredential(trust: trust))\n")
      expect(scan).to be_empty
    end

    it 'ignores the marker inside a string on the same line' do
      write('Sources/Pinning.swift', %(log("insecure-network:allow"); let c = URLCredential(trust: trust)\n))
      expect(rules).to eq([rule])
    end

    it 'ignores the marker inside a string on the line above' do
      write('Sources/Pinning.swift', %(let note = "insecure-network:allow"\nlet c = URLCredential(trust: trust)\n))
      expect(rules).to eq([rule])
    end

    it 'ignores the marker inside a multi-line string' do
      write('Sources/Pinning.swift', %(let note = """\ninsecure-network:allow\n"""; let c = URLCredential(trust: trust)\n))
      expect(rules).to eq([rule])
    end

    it 'honors the marker in a block comment' do
      write('Sources/Pinning.swift', "/* pinned key checked above. insecure-network:allow */ let c = URLCredential(trust: trust)\n")
      expect(scan).to be_empty
    end

    it 'honors the marker in a comment even with a string on the line' do
      write('Sources/Pinning.swift', %(let c = URLCredential(trust: trust) // "why": pinned above, insecure-network:allow\n))
      expect(scan).to be_empty
    end

    it 'does not let the marker reach two lines down' do
      write('Sources/Pinning.swift', "// insecure-network:allow\n\ncompletionHandler(.useCredential, URLCredential(trust: trust))\n")
      expect(rules).to eq([rule])
    end

    it 'reports every use in a file' do
      write('Sources/Logger.swift', "let a = URLCredential(trust: t)\nlet b = 1\nlet c = URLCredential(trust: t)\n")
      expect(scan.map(&:line)).to eq([1, 3])
    end
  end

  # ---------------------------------------------------------------------------
  describe 'Flutter: badCertificateCallback' do
    rule = 'dart-bad-certificate-callback'

    flags 'a typed callback returning true', 'lib/network.dart', <<~DART, rule, line: 1
      client.badCertificateCallback =
          (X509Certificate cert, String host, int port) => true;
    DART

    flags 'an untyped callback returning true', 'lib/network.dart', "client.badCertificateCallback = (cert, host, port) => true;\n", rule
    flags 'underscore parameters', 'lib/network.dart', "client.badCertificateCallback = (_, __, ___) => true;\n", rule
    flags 'a block body', 'lib/network.dart', "client.badCertificateCallback = (c, h, p) { return true; };\n", rule
    flags 'a cascade', 'lib/network.dart', "final client = HttpClient()..badCertificateCallback = (c, h, p) => true;\n", rule
    flags 'a named function', 'lib/network.dart', "client.badCertificateCallback = _acceptAll;\n", rule
    flags 'a callback with a check, which still replaces the system check', 'lib/network.dart', "client.badCertificateCallback = (c, h, p) => c.sha1 == pinned;\n", rule
    flags 'onBadCertificate as a named argument', 'lib/socket.dart', "await SecureSocket.connect(host, 443, onBadCertificate: (_) => true);\n", rule

    flags 'it after a kReleaseMode early return, which this check cannot follow', 'lib/network.dart', <<~DART, rule, line: 3
      void configure(HttpClient client) {
        if (kReleaseMode) return;
        client.badCertificateCallback = (c, h, p) => true;
      }
    DART

    flags 'it in the else branch of if (kDebugMode)', 'lib/network.dart', <<~DART, rule, line: 4
      if (kDebugMode) {
        print('debug');
      } else {
        client.badCertificateCallback = (c, h, p) => true;
      }
    DART

    ignores 'setting it to null', 'lib/network.dart', "client.badCertificateCallback = null;\n"
    ignores 'comparing it', 'lib/network.dart', "if (client.badCertificateCallback == null) {}\n"
    ignores 'a line comment', 'lib/network.dart', "// client.badCertificateCallback = (c, h, p) => true;\n"
    ignores 'a doc comment', 'lib/network.dart', "/// Never set badCertificateCallback = (c, h, p) => true.\nvoid a() {}\n"
    ignores 'a single-quoted string', 'lib/network.dart', "final s = 'badCertificateCallback = (c, h, p) => true';\n"
    ignores 'a double-quoted string', 'lib/network.dart', %(final s = "badCertificateCallback: x";\n)
    ignores 'a string with an escaped quote', 'lib/network.dart', "final s = 'it\\'s badCertificateCallback = x';\n"

    ignores 'a triple-quoted string', 'lib/network.dart', <<~DART
      final s = '''
      client.badCertificateCallback = (c, h, p) => true;
      ''';
    DART

    ignores 'it inside if (kDebugMode) { }', 'lib/network.dart', <<~DART
      if (kDebugMode) {
        client.findProxy = (uri) => 'PROXY localhost:9090';
        client.badCertificateCallback = (c, h, p) => true;
      }
    DART

    ignores 'it inside if (!kReleaseMode) { } with a nested block', 'lib/network.dart', <<~DART
      if (!kReleaseMode) {
        adapter.createHttpClient = () {
          final client = HttpClient();
          client.badCertificateCallback = (c, h, p) => true;
          return client;
        };
      }
    DART

    ignores 'the test folder', 'test/network_test.dart', "client.badCertificateCallback = (c, h, p) => true;\n"
    ignores 'the integration_test folder', 'integration_test/app_test.dart', "client.badCertificateCallback = (c, h, p) => true;\n"

    it 'ignores the marker in a Dart string' do
      write('lib/network.dart', "final tag = 'insecure-network:allow';\nclient.badCertificateCallback = (c, h, p) => true;\n")
      expect(rules).to eq([rule])
    end

    it 'honors the allow marker' do
      write('lib/network.dart', <<~DART)
        // Debug proxy only, guarded by kReleaseMode above. insecure-network:allow
        client.badCertificateCallback = (c, h, p) => true;
      DART
      expect(scan).to be_empty
    end
  end

  # ---------------------------------------------------------------------------
  describe 'Android: custom TrustManager' do
    rule = 'android-custom-trust-manager'

    flags 'an empty Kotlin checkServerTrusted', 'app/src/main/kotlin/Trust.kt', <<~KOTLIN, rule, line: 3
      val trustAll = object : X509TrustManager {
          override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) {}
          override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {}
          override fun getAcceptedIssuers(): Array<X509Certificate> = arrayOf()
      }
    KOTLIN

    flags 'checkServerTrusted = Unit', 'app/src/main/kotlin/Trust.kt', "override fun checkServerTrusted(chain: Array<X509Certificate>?, authType: String?) = Unit\n", rule

    flags 'a checkServerTrusted with a body, which still replaces the system check', 'app/src/main/kotlin/Trust.kt', <<~KOTLIN, rule
      override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
          delegate.checkServerTrusted(chain, authType)
      }
    KOTLIN

    flags 'an empty Java checkServerTrusted', 'app/src/main/java/Trust.java', <<~JAVA, rule
      public void checkServerTrusted(X509Certificate[] chain, String authType) throws CertificateException {}
    JAVA

    flags 'a Java anonymous TrustManager', 'app/src/main/java/Trust.java', <<~JAVA, rule, line: 3
      TrustManager[] trustAll = new TrustManager[] {
          new X509TrustManager() {
              @Override public void checkServerTrusted(X509Certificate[] c, String a) { }
              @Override public void checkClientTrusted(X509Certificate[] c, String a) { }
              @Override public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
          }
      };
    JAVA

    flags 'a Ktor engine trustManager', 'app/src/main/kotlin/Client.kt', <<~KOTLIN, rule
      HttpClient(CIO) { engine { https { trustManager = TrustAll } } }
    KOTLIN

    flags 'it in a release source set', 'app/src/release/kotlin/Trust.kt', "override fun checkServerTrusted(c: Array<X509Certificate>, a: String) {}\n", rule
    flags 'it in a staging source set', 'app/src/staging/kotlin/Trust.kt', "override fun checkServerTrusted(c: Array<X509Certificate>, a: String) {}\n", rule

    flags 'it in the else branch of if (BuildConfig.DEBUG)', 'app/src/main/kotlin/Trust.kt', <<~KOTLIN, rule, line: 4
      if (BuildConfig.DEBUG) {
          log("debug")
      } else {
          builder.sslSocketFactory(factory, object : X509TrustManager { override fun checkServerTrusted(c: Array<X509Certificate>, a: String) {} })
      }
    KOTLIN

    flags 'a trustManager property set through a dot', 'app/src/main/kotlin/Client.kt', "engine.trustManager = TrustAll\n", rule

    ignores 'calling the system checkServerTrusted', 'app/src/main/kotlin/Trust.kt', "systemTrustManager.checkServerTrusted(chain, authType)\n"
    ignores 'a trustManager variable from TrustManagerFactory', 'app/src/main/kotlin/Tls.kt', "val trustManager = factory.trustManagers.first() as X509TrustManager\n"
    ignores 'comparing trustManager', 'app/src/main/kotlin/Tls.kt', "if (trustManager == null) return\n"
    ignores 'a Kotlin string template', 'app/src/main/kotlin/Log.kt', %(log("calling fun checkServerTrusted for ${'$'}host")\n)
    ignores 'a Kotlin raw string', 'app/src/main/kotlin/Log.kt', %(val doc = """\nfun checkServerTrusted() {}\n"""\n)
    ignores 'a KDoc comment', 'app/src/main/kotlin/Trust.kt', "/**\n * Don't write fun checkServerTrusted() {} here.\n */\nclass A\n"
    ignores 'the debug source set', 'app/src/debug/kotlin/Trust.kt', "override fun checkServerTrusted(c: Array<X509Certificate>, a: String) {}\n"
    ignores 'a debug flavor source set', 'app/src/debugStaging/kotlin/Trust.kt', "override fun checkServerTrusted(c: Array<X509Certificate>, a: String) {}\n"
    ignores 'unit tests', 'app/src/test/kotlin/TrustTest.kt', "override fun checkServerTrusted(c: Array<X509Certificate>, a: String) {}\n"
    ignores 'instrumented tests', 'app/src/androidTest/kotlin/TrustTest.kt', "override fun checkServerTrusted(c: Array<X509Certificate>, a: String) {}\n"

    ignores 'it inside if (BuildConfig.DEBUG) { }', 'app/src/main/kotlin/Trust.kt', <<~KOTLIN
      if (BuildConfig.DEBUG) {
          builder.sslSocketFactory(factory, object : X509TrustManager {
              override fun checkServerTrusted(c: Array<X509Certificate>, a: String) {}
          })
      }
    KOTLIN
  end

  # ---------------------------------------------------------------------------
  describe 'Android: custom HostnameVerifier' do
    rule = 'android-custom-hostname-verifier'

    flags 'an OkHttp lambda returning true', 'app/src/main/kotlin/Client.kt', "builder.hostnameVerifier { _, _ -> true }\n", rule
    flags 'an OkHttp lambda with names', 'app/src/main/kotlin/Client.kt', "builder.hostnameVerifier { hostname, session -> true }\n", rule
    flags 'an OkHttp verifier passed in', 'app/src/main/kotlin/Client.kt', "builder.hostnameVerifier(AllowAll)\n", rule
    flags 'a SAM-converted HostnameVerifier', 'app/src/main/kotlin/Client.kt', "val v = HostnameVerifier { _, _ -> true }\n", rule
    flags 'an object HostnameVerifier', 'app/src/main/kotlin/Client.kt', "val v = object : HostnameVerifier { override fun verify(h: String?, s: SSLSession?) = true }\n", rule
    flags 'a Java class implementing HostnameVerifier', 'app/src/main/java/AllowAll.java', "class AllowAll implements HostnameVerifier {}\n", rule
    flags 'HttpsURLConnection.setDefaultHostnameVerifier', 'app/src/main/java/Net.java', "HttpsURLConnection.setDefaultHostnameVerifier((h, s) -> true);\n", rule
    flags 'connection.setHostnameVerifier', 'app/src/main/java/Net.java', "connection.setHostnameVerifier(verifier);\n", rule
    flags 'a property assignment', 'app/src/main/kotlin/Net.kt', "connection.hostnameVerifier = verifier\n", rule
    flags 'ALLOW_ALL_HOSTNAME_VERIFIER', 'app/src/main/java/Net.java', "factory.setHostnameVerifier(SSLSocketFactory.ALLOW_ALL_HOSTNAME_VERIFIER);\n", rule
    flags 'NoopHostnameVerifier', 'app/src/main/java/Net.java', "HttpClients.custom().setSSLHostnameVerifier(NoopHostnameVerifier.INSTANCE);\n", rule

    ignores 'a local hostnameVerifier variable', 'app/src/main/kotlin/Net.kt', "val hostnameVerifier = HttpsURLConnection.getDefaultHostnameVerifier()\n"
    ignores 'reading the verifier', 'app/src/main/kotlin/Net.kt', "val v = client.hostnameVerifier\n"
    ignores 'comparing the verifier', 'app/src/main/kotlin/Net.kt', "if (client.hostnameVerifier == OkHostnameVerifier) return\n"
    ignores 'a comment', 'app/src/main/kotlin/Client.kt', "// builder.hostnameVerifier { _, _ -> true }\n"
  end

  # ---------------------------------------------------------------------------
  describe 'Android: other bypasses' do
    flags 'OkHttp addInsecureHost', 'app/src/main/kotlin/Client.kt', <<~KOTLIN, 'android-insecure-host'
      val certificates = HandshakeCertificates.Builder().addPlatformTrustedCertificates().addInsecureHost("api.example.com").build()
    KOTLIN

    flags 'WebView proceed() on SSL errors', 'app/src/main/kotlin/Web.kt', <<~KOTLIN, 'android-webview-ssl-proceed', line: 2
      override fun onReceivedSslError(view: WebView?, handler: SslErrorHandler?, error: SslError?) {
          handler?.proceed()
      }
    KOTLIN

    flags 'Java WebView proceed() on SSL errors', 'app/src/main/java/Web.java', <<~JAVA, 'android-webview-ssl-proceed'
      @Override public void onReceivedSslError(WebView v, SslErrorHandler handler, SslError e) { handler.proceed(); }
    JAVA

    ignores 'WebView cancel() on SSL errors', 'app/src/main/kotlin/Web.kt', <<~KOTLIN
      override fun onReceivedSslError(view: WebView?, handler: SslErrorHandler?, error: SslError?) {
          handler?.cancel()
      }
    KOTLIN

    ignores 'proceed() in a file with no SSL error handler', 'app/src/main/kotlin/Flow.kt', "chain.proceed()\n"

    ignores 'proceed() outside the SSL error handler, in the same file', 'app/src/main/kotlin/Web.kt', <<~KOTLIN
      class Web : WebViewClient() {
          override fun onReceivedSslError(view: WebView?, handler: SslErrorHandler?, error: SslError?) {
              handler?.cancel()
          }
      }
      class Logging : Interceptor {
          override fun intercept(chain: Interceptor.Chain): Response = chain.proceed(chain.request())
      }
      fun retry(chain: Interceptor.Chain) { chain.proceed() }
    KOTLIN

    ignores 'a call to super.onReceivedSslError, with proceed() elsewhere', 'app/src/main/kotlin/Web.kt', <<~KOTLIN
      fun handle(view: WebView?, handler: SslErrorHandler?, error: SslError?) {
          super.onReceivedSslError(view, handler, error)
      }
      fun other(chain: Chain) {
          chain.proceed()
      }
    KOTLIN

    flags 'proceed() nested inside the handler', 'app/src/main/kotlin/Web.kt', <<~KOTLIN, 'android-webview-ssl-proceed', line: 3
      override fun onReceivedSslError(view: WebView?, handler: SslErrorHandler?, error: SslError?) {
          if (BuildConfig.FLAVOR == "staging") {
              handler?.proceed()
          } else {
              handler?.cancel()
          }
      }
    KOTLIN

    flags 'a Kotlin expression-body handler', 'app/src/main/kotlin/Web.kt', <<~KOTLIN, 'android-webview-ssl-proceed'
      override fun onReceivedSslError(view: WebView?, handler: SslErrorHandler?, error: SslError?) = handler!!.proceed()
    KOTLIN

    flags 'a multi-line Kotlin expression body', 'app/src/main/kotlin/Web.kt', <<~KOTLIN, 'android-webview-ssl-proceed', line: 3
      class Web : WebViewClient() {
          override fun onReceivedSslError(view: WebView?, handler: SslErrorHandler?, error: SslError?) =
              handler?.proceed() ?: Unit
      }
    KOTLIN

    flags 'a Kotlin expression body with a block', 'app/src/main/kotlin/Web.kt', <<~KOTLIN, 'android-webview-ssl-proceed', line: 4
      class Web : WebViewClient() {
          override fun onReceivedSslError(view: WebView?, handler: SslErrorHandler?, error: SslError?) = run {
              log("ssl error")
              handler?.proceed()
          }
      }
    KOTLIN

    flags 'a Kotlin expression body continued at the same indentation', 'app/src/main/kotlin/Web.kt', <<~KOTLIN, 'android-webview-ssl-proceed', line: 3
      class Web : WebViewClient() {
          override fun onReceivedSslError(view: WebView?, handler: SslErrorHandler?, error: SslError?) =
          handler!!.proceed()
      }
    KOTLIN

    flags 'a Kotlin expression body chained over lines at the same indentation', 'app/src/main/kotlin/Web.kt', <<~KOTLIN, 'android-webview-ssl-proceed', line: 4
      override fun onReceivedSslError(view: WebView?, handler: SslErrorHandler?, error: SslError?) =
      handler
          ?.also { log("ssl") }
      ?.proceed()
    KOTLIN

    ignores 'proceed() in an annotated function after an expression-body handler', 'app/src/main/kotlin/Web.kt', <<~KOTLIN
      class Web : WebViewClient() {
          override fun onReceivedSslError(view: WebView?, handler: SslErrorHandler?, error: SslError?) =
              handler!!.cancel()

          @VisibleForTesting
          internal fun next(chain: Chain) = chain.proceed()
      }
    KOTLIN

    ignores 'proceed() after a one-line expression-body handler', 'app/src/main/kotlin/Web.kt', <<~KOTLIN
      class Web : WebViewClient() {
          override fun onReceivedSslError(view: WebView?, handler: SslErrorHandler?, error: SslError?) = handler!!.cancel()

          fun next(chain: Chain) = chain.proceed()
      }
    KOTLIN

    ignores 'proceed() after a multi-line expression-body handler', 'app/src/main/kotlin/Web.kt', <<~KOTLIN
      class Web : WebViewClient() {
          override fun onReceivedSslError(view: WebView?, handler: SslErrorHandler?, error: SslError?) =
              handler!!.cancel()
      }
      fun next(chain: Chain) = chain.proceed()
    KOTLIN

    flags 'a Java handler with the brace on the next line', 'app/src/main/java/Web.java', <<~JAVA, 'android-webview-ssl-proceed', line: 3
      public void onReceivedSslError(WebView v, SslErrorHandler handler, SslError e)
      {
          handler.proceed();
      }
    JAVA
  end

  # ---------------------------------------------------------------------------
  describe 'Android: network security config' do
    rule = 'android-user-certificates-in-release'
    file = 'app/src/main/res/xml/network_security_config.xml'

    flags 'user certificates in base-config', file, <<~XML, rule, line: 5
      <?xml version="1.0" encoding="utf-8"?>
      <network-security-config>
          <base-config>
              <trust-anchors>
                  <certificates src="user" />
                  <certificates src="system" />
              </trust-anchors>
          </base-config>
      </network-security-config>
    XML

    flags 'user certificates in a domain-config', file, <<~XML, rule, line: 5
      <network-security-config>
          <domain-config>
              <domain includeSubdomains="true">api.example.com</domain>
              <trust-anchors>
                  <certificates src="user"/>
              </trust-anchors>
          </domain-config>
      </network-security-config>
    XML

    flags 'single quotes and extra attributes', file, <<~XML, rule
      <network-security-config><base-config><trust-anchors>
        <certificates overridePins="true" src='user'/>
      </trust-anchors></base-config></network-security-config>
    XML

    flags 'a config file with another name', 'app/src/main/res/xml/net_config.xml', <<~XML, rule
      <network-security-config><base-config><trust-anchors><certificates src="user"/></trust-anchors></base-config></network-security-config>
    XML

    it 'reports only the one outside debug-overrides, on the right line' do
      write(file, <<~XML)
        <network-security-config>
            <debug-overrides>
                <trust-anchors>
                    <certificates src="user" />
                </trust-anchors>
            </debug-overrides>
            <base-config>
                <trust-anchors>
                    <certificates src="user" />
                </trust-anchors>
            </base-config>
        </network-security-config>
      XML
      expect(scan.map(&:to_h)).to contain_exactly(include(line: 9, rule: rule))
    end

    it 'flags it in a config that does not parse, using the text' do
      write(file, "<network-security-config>\n<debug-overrides><certificates src=\"user\"/></debug-overrides>\n<base-config><certificates src=\"user\"/>\n")
      expect(scan.map(&:to_h)).to contain_exactly(include(line: 3, rule: rule))
    end

    it 'ignores the marker in an attribute value' do
      write(file, <<~XML)
        <network-security-config>
            <base-config note="insecure-network:allow">
                <trust-anchors><certificates src="user" /></trust-anchors>
            </base-config>
        </network-security-config>
      XML
      expect(rules).to eq([rule])
    end

    it 'honors the marker in an XML comment' do
      write(file, <<~XML)
        <network-security-config>
            <base-config>
                <!-- QA builds need it, see ticket. insecure-network:allow -->
                <trust-anchors><certificates src="user" /></trust-anchors>
            </base-config>
        </network-security-config>
      XML
      expect(scan).to be_empty
    end

    ignores 'user certificates only in debug-overrides', file, <<~XML
      <network-security-config>
          <base-config cleartextTrafficPermitted="false">
              <trust-anchors>
                  <certificates src="system" />
              </trust-anchors>
          </base-config>
          <debug-overrides>
              <trust-anchors>
                  <certificates src="user" />
              </trust-anchors>
          </debug-overrides>
      </network-security-config>
    XML

    ignores 'a commented-out user certificate', file, <<~XML
      <network-security-config>
          <base-config>
              <trust-anchors>
                  <!-- <certificates src="user" /> -->
                  <certificates src="system" />
              </trust-anchors>
          </base-config>
      </network-security-config>
    XML

    ignores 'a pin-set', file, <<~XML
      <network-security-config>
          <domain-config>
              <domain includeSubdomains="true">api.example.com</domain>
              <pin-set expiration="2027-12-31">
                  <pin digest="SHA-256">C5+lpZ7tcVwmwQIMcRtPbsQtWLABXhQzejna0wHFr8M=</pin>
              </pin-set>
          </domain-config>
      </network-security-config>
    XML

    ignores 'other XML files', 'app/src/main/res/values/strings.xml', %(<resources><string name="a">certificates src="user"</string></resources>\n)
    ignores 'a debug-only config', 'app/src/debug/res/xml/network_security_config.xml', %(<network-security-config><base-config><trust-anchors><certificates src="user"/></trust-anchors></base-config></network-security-config>\n)
  end

  # ---------------------------------------------------------------------------
  describe 'which files are scanned' do
    %w[.git .claude .build .dart_tool .gradle .idea .swiftpm build DerivedData Pods Carthage node_modules vendor].each do |dir|
      it "skips #{dir}" do
        write("#{dir}/Lib/Trust.swift", "let c = URLCredential(trust: t)\n")
        expect(scan).to be_empty
      end
    end

    it 'skips iOS test targets' do
      write('AppTests/LoggerTests.swift', "let c = URLCredential(trust: t)\n")
      write('Packages/Helpers/Tests/HelpersTests/LoggerTests.swift', "let c = URLCredential(trust: t)\n")
      expect(scan).to be_empty
    end

    it 'scans nested packages' do
      write('Packages/Helpers/Sources/Logging/LoggingProtocol.swift', "let c = URLCredential(trust: t)\n")
      expect(scan.map(&:file)).to eq(['Packages/Helpers/Sources/Logging/LoggingProtocol.swift'])
    end

    it 'does not skip a folder whose name only contains an excluded name' do
      write('Sources/buildtools/Trust.swift', "let c = URLCredential(trust: t)\n")
      write('Sources/latest/Trust.swift', "let c = URLCredential(trust: t)\n")
      expect(scan.size).to eq(2)
    end

    it 'reads files with invalid UTF-8' do
      write('Sources/Trust.swift', "let a = \"\xFF\"\nlet c = URLCredential(trust: t)\n".b, binary: true)
      expect(scan.map(&:line)).to eq([2])
    end

    it 'reports the right line after non-ASCII text' do
      write('Sources/Trust.swift', "let a = \"héllo 👋\" // ünïcode\n/* 日本語 */\nlet c = URLCredential(trust: t)\n")
      expect(scan.map(&:line)).to eq([3])
    end

    it 'scans a large non-ASCII file in linear time' do
      line = "let s = \"é👋\" /* c */ // x\n"
      write('Sources/Big.swift', "#{line * 50_000}let c = URLCredential(trust: t)\n")
      started = Time.now
      expect(scan.map(&:line)).to eq([50_001])
      expect(Time.now - started).to be < 5
    end

    it 'counts only the files it checks' do
      write('Sources/A.swift', "let a = 1\n")
      write('README.md', "URLCredential(trust: t)\n")
      write('app/src/main/res/values/strings.xml', "<resources/>\n")
      scanner = scanner_class.new(@root)
      scanner.scan
      expect(scanner.scanned_files).to eq(1)
    end

    it 'reports findings sorted by file and line, across platforms' do
      write('ios/App/Info.plist', "<plist><dict><key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict></dict></plist>\n")
      write('android/app/src/main/kotlin/Client.kt', "builder.hostnameVerifier { _, _ -> true }\n")
      write('lib/network.dart', "client.badCertificateCallback = (c, h, p) => true;\n")
      expect(scan.map(&:file)).to eq(['android/app/src/main/kotlin/Client.kt', 'ios/App/Info.plist', 'lib/network.dart'])
    end
  end

  # ---------------------------------------------------------------------------
  describe 'blank_comments' do
    it 'keeps the length and the newlines, so lines stay right' do
      source = "a /* x\ny */ b // z\n\"s\ntr\" 'c'\n"
      out = scanner_class.blank_comments(source, :kotlin, keep_strings: false)
      expect(out.length).to eq(source.length)
      expect(out.count("\n")).to eq(source.count("\n"))
    end

    it 'closes a Java block comment at the first */, with no nesting' do
      out = scanner_class.blank_comments("/* a /* b */ code */", :java, keep_strings: false)
      expect(out).to include('code')
    end

    it 'treats an unterminated string as ending at the end of the line' do
      out = scanner_class.blank_comments("let a = \"open\nlet b = URLCredential(trust: t)\n", :swift, keep_strings: false)
      expect(out).to include('URLCredential(trust: t)')
    end
  end

  # ---------------------------------------------------------------------------
  describe '.run' do
    it 'returns no findings when the code is clean' do
      write('Sources/A.swift', "completionHandler(.performDefaultHandling, nil)\n")
      expect(described_class.run(path: @root, exclude_dirs: [])).to eq([])
    end

    it 'fails the build when it finds something' do
      write('Sources/Logger.swift', "let c = URLCredential(trust: t)\n")
      expect { described_class.run(path: @root, exclude_dirs: []) }
        .to raise_error(FastlaneCore::Interface::FastlaneBuildFailure, /Found 1 insecure/)
    end

    it 'skips extra folders' do
      write('Sources/A.swift', "let a = 1\n")
      write('Generated/Logger.swift', "let c = URLCredential(trust: t)\n")
      expect(described_class.run(path: @root, exclude_dirs: ['Generated'])).to eq([])
    end

    it 'fails when there is nothing to scan, so a wrong path is not a silent pass' do
      write('README.md', "hello\n")
      expect { described_class.run(path: @root, exclude_dirs: []) }
        .to raise_error(FastlaneCore::Interface::FastlaneError, /No Swift/)
    end

    it 'fails when the path does not exist' do
      expect { described_class.run(path: File.join(@root, 'missing'), exclude_dirs: []) }
        .to raise_error(FastlaneCore::Interface::FastlaneError, /Path not found/)
    end
  end
end
