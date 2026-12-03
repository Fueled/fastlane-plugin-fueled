# fueled plugin

[![fastlane Plugin Badge](https://rawcdn.githack.com/fastlane/fastlane/master/fastlane/assets/plugin-badge.svg)](https://rubygems.org/gems/fastlane-plugin-fueled)
![Version](https://img.shields.io/github/v/release/Fueled/fastlane-plugin-fueled)

## Getting Started

This project is a [_fastlane_](https://github.com/fastlane/fastlane) plugin. To get started
with `fastlane-plugin-fueled`, add it to your project by adding:

```
gem 'fastlane-plugin-fueled', git: "https://github.com/Fueled/fastlane-plugin-fueled"
```

## About Fueled Fastlane plugin

This plugin embeds build steps that we use in our CI/CD pipeline at Fueled. It has steps that could
be reused easily by any project, on any platform (ios/android), and some others that are really
Fueled specific.

## Available Actions

* Common
    - [check_insecure_network](#user-content-check_insecure_network)
    - [create_github_release](#user-content-create_github_release)
    - [generate_changelog](#user-content-generate_changelog)
    - [is_build_necessary](#user-content-is_build_necessary)
    - [move_linear_tickets](#user-content-move_linear_tickets)
    - [use_git_credential_store](#user-content-use_git_credential_store)
    - [tag](#user-content-tag)
    - [upload_to_app_center](#user-content-upload_to_app_center)
* iOS
    - [define_versions_ios](#user-content-define_versions_ios)
    - [encrypt_certificate](#user-content-encrypt_certificate)
    - [ensure_certificates](#user-content-ensure_certificates)
    - [ensure_provisioning_profiles](#user-content-ensure_provisioning_profiles)
    - [generate_secrets_ios](#generate_secrets_ios)
    - [install_wwdr_certificate](#user-content-install_wwdr_certificate)
    - [set_app_versions_plist_ios](#user-content-set_app_versions_plist_ios)
    - [set_app_versions_xcodeproj_ios](#user-content-set_app_versions_xcodeproj_ios)
    - [check_code_coverage_ios](#user-content-check_code_coverage_ios)
    - [generate_code_coverage_reports_ios](#user-content-generate_code_coverage_reports_ios)
    - [upload_to_app_store](#user-content-upload_to_app_store)
    - [upload_to_test_fairy_ios](#user-content-upload_to_test_fairy_ios)
* Android
    - [define_versions_android](#user-content-define_versions_android)
    - [set_app_versions_android](#user-content-set_app_versions_android)
    - [upload_to_test_fairy_android](#user-content-upload_to_test_fairy_android)
* Flutter
    - [define_versions_flutter](#user-content-define_versions_flutter)
    - [set_app_versions_flutter](#user-content-set_app_versions_flutter)
    - [formatting_checks_flutter](#user-content-formatting_checks_flutter)
    - [generate_files_flutter](#user-content-generate_files_flutter)
    - [unit_tests_flutter](#user-content-unit_tests_flutter)
    - [integration_tests_flutter](#user-content-unit_tests_flutter)
* React Native
    - [define_versions_react_native](#user-content-define_versions_react_native)

## Example

We use `dotenv` files to specify most of the values being used by the actions. The advantage is that
you can have several `dotenv` files, depending on the build target, or even the audience you intend
to deliver the build to.

Note that sensitive data should be hosted outside of the dotenv file, and passed at build time.

Here is an example of a `dotenv` file for the iOS platform :

```
# General
GITHUB_TOKEN=$GITHUB_TOKEN
REPOSITORY_NAME=$REPOSITORY_NAME
WORKSPACE=App.xcworkspace
PROJECT_PATH=App.xcodeproj
BUILD_CONFIGURATION=Debug
SCHEME=SchemeToBuild
EXPORT_METHOD=enterprise
VERSION_BUMP_TYPE=minor
# Signing
APP_STORE_CONNECT_KEY_ID=$APP_STORE_CONNECT_KEY_ID
APP_STORE_CONNECT_ISSUER_ID=$APP_STORE_CONNECT_ISSUER_ID
APP_STORE_CONNECT_KEY_FILE=$APP_STORE_CONNECT_KEY_FILE
BUNDLE_ID=com.example.app
PROVISIONING_PROFILE_TYPE=IOS_APP_STORE
# Appcenter
AC_API_TOKEN=$APPCENTER_API_TOKEN
AC_OWNER_NAME=OwnerName
AC_APP_NAME=AppName
AC_DISTRIBUTION_GROUPS="Alpha Release,Collaborators"
AC_NOTIFY_TESTERS=true
# Testflight
TESTFLIGHT_USERNAME=$APPLE_ID
TESTFLIGHT_APP_SPECIFIC_PASSWORD=$APPLE_APP_PASSWORD
```

Here is a sample iOS Fastfile leveraging this plugin.

```
fastlane_version "2.197.0"
opt_out_usage

platform :ios do
  keychain_name = "temp"
  keychain_password = "foo"

  lane :app_center do
    pre_build
    define_versions_ios
    set_app_versions_xcodeproj_ios
    build
    upload_to_app_center
    tag
    create_github_release
    post_build
  end

  lane :app_store do
    pre_build
    define_versions_ios
    set_app_versions_xcodeproj_ios
    build
    upload_to_testflight
    tag
    create_github_release
    post_build
  end

  lane :tests do
    run_tests(
      workspace: ENV['WORKSPACE'],
      devices: ["iPhone 17"],
      scheme: ENV['SCHEME']
    )
  end

  private_lane :pre_build do
    create_keychain(
      name: keychain_name,
      default_keychain: true,
      password: keychain_password,
      unlock: true,
      timeout: 0
    )
    install_wwdr_certificate(
      keychain_name: keychain_name,
      keychain_password: keychain_password
    )
    ensure_certificates(
      keychain_name: keychain_name,
      keychain_password: keychain_password
    )
    ensure_provisioning_profiles(
      bundle_id: ENV['BUNDLE_ID'],
      profile_type: ENV['PROVISIONING_PROFILE_TYPE'] || 'IOS_APP_STORE'
    )
    generate_changelog
  end

  private_lane :post_build do
    delete_keychain(
      name: keychain_name
    )
  end

  private_lane :build do
    build_ios_app(
      workspace: ENV['WORKSPACE'],
      configuration: ENV['BUILD_CONFIGURATION'],
      scheme: ENV['SCHEME'],
      silent: true,
      clean: false,
      disable_xcpretty: false,
      export_options: {
        method: ENV['EXPORT_METHOD']
      }
    )
  end
end
```

## Parameters

#### `check_insecure_network`

Fail when the code turns off TLS certificate checks or App Transport Security. Run it in the PR check lane.

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `path` <br/> `INSECURE_NETWORK_CHECK_PATH` | The folder to scan | `.` |
| `exclude_dirs` <br/> `INSECURE_NETWORK_CHECK_EXCLUDE_DIRS` | Extra folder names to skip | `[]` |

What it reports:

| Rule | Platform | What |
|---|---|---|
| `ats-arbitrary-loads` | iOS | `NSAllowsArbitraryLoads` on, in an Info.plist (XML or binary), XcodeGen `project.yml` or Tuist manifest |
| `ios-custom-server-trust` | iOS | `URLCredential(trust:)`, `credentialForTrust:`, Alamofire `DisabledTrustEvaluator` |
| `dart-bad-certificate-callback` | Flutter | Any `badCertificateCallback` or `onBadCertificate` (except `= null`) |
| `android-custom-trust-manager` | Android | Any custom `checkServerTrusted`, or setting `trustManager` |
| `android-custom-hostname-verifier` | Android | Any custom `HostnameVerifier`, `ALLOW_ALL_HOSTNAME_VERIFIER`, `NoopHostnameVerifier` |
| `android-insecure-host` | Android | OkHttp `addInsecureHost` |
| `android-webview-ssl-proceed` | Android | `proceed()` in `onReceivedSslError` |
| `android-user-certificates-in-release` | Android | `<certificates src="user">` outside `<debug-overrides>` |

How it reads the code:

- Plists, network security configs and YAML are parsed, not pattern matched.
- In source files, comments and strings are ignored.
- Any custom trust code is reported, even one that looks safe: a pattern can't tell a real check from a broken one.
- Code that never ships is skipped: `#if DEBUG` / `#ifdef DEBUG` blocks, `if (BuildConfig.DEBUG) { }`, `if (kDebugMode) { }` and `if (!kReleaseMode) { }` blocks, `src/debug*`, and test folders (`src/test`, `src/androidTest`, `*Tests`, `test`, `integration_test`).
- To keep one on purpose (for example real pinning), add a comment with `insecure-network:allow` and the reason, on that line or the line above:

```swift
// Pinned key checked above. insecure-network:allow
completionHandler(.useCredential, URLCredential(trust: serverTrust))
```

```ruby
check_insecure_network
check_insecure_network(path: "clients", exclude_dirs: ["Generated"])
```

#### `create_github_release`

Creates a Github Release for the given tag, and changelog

Only create a GH release if triggered on CI

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `short_version_string` <br/> NONE | The short version string (eg: 0.2.6) | `Actions.lane_context[SharedValues::SHORT_VERSION_STRING]` | |
| `build_number` <br/> NONE | The build number (eg: 625) | `Actions.lane_context[SharedValues::FUELED_BUILD_NUMBER]` |
| `build_config` <br/> `BUILD_CONFIGURATION` | The build configuration (eg: Debug) | `Debug` |
| `repository_name` <br/> `REPOSITORY_NAME` | The repository name (eg: fueled/zenni-ios) | |
| `github_token` <br/> `GITHUB_TOKEN` | A Github Token to interact with the GH APIs | |
| `upload_assets` <br/> `UPLOAD_ASSETS` | Assets to be included with the release | `Helper::FueledHelper.default_output_file` |

#### `define_versions_android`

Sets the new build version name and build number as shared values. In case
the `DISABLE_VERSION_LIMIT` environment variable is not set we cap the version bumping limit to
1.x.x.

This action sets shared values for build number (`SharedValues::FUELED_BUILD_NUMBER`) and build
version name (`SharedValues::SHORT_VERSION_STRING`). Your Fastfile should use these values in a next
step to set them to the project accordingly (set_app_versions_android or set_app_versions_android).

| Key & Env Var                                         | Description | Default Value
|-------------------------------------------------------|--------------------|---------------|
| `bump_type` <br/> `VERSION_BUMP_TYPE`                 | The version to bump (`major`, `minor`, `patch`, or `none`) | `none`        |
| `disable_version_limit` <br/> `DISABLE_VERSION_LIMIT` | When true it skips the version limiting currently set for `1.x.x`+ versions | `false`       |
| `build_type` <br/> `BUILD_CONFIGURATION`              | This is used to retrieve tag belonging to this build_type | `none`

#### `define_versions_flutter`

Sets the new version (--build-name) and build number (--build-number) as shared values, without
setting them in the pubspec.

This action sets shared values for *build-number* (`SharedValues::FUELED_BUILD_NUMBER`) and *
build-name*(`SharedValues::SHORT_VERSION_STRING`). Your Fastfile should use these values in a next
step to set them to the project accordingly (`set_app_versions_flutter`). In case
the `DISABLE_VERSION_LIMIT` environment variable is not set we cap the version bumping limit to
1.x.x.

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `bump_type` <br/> `VERSION_BUMP_TYPE` | The version to bump (`major`, `minor`, `patch`, or `none`) | `none`
| `disable_version_limit` <br/> `DISABLE_VERSION_LIMIT` | When true it skips the version limiting currently set for `1.x.x`+ versions | `false`       |
| `build_type` <br/> `BUILD_CONFIGURATION` | This is used to retrieve tag belonging to this build_type | `none`

#### `define_versions_ios`

Sets the new CFBundleVersion and CFBundleShortVersion as shared values, without setting them in the
project. In case the `` environment variable is not set we cap the version bumping limit to 1.x.x.

This action sets shared values for `CFBundleVersion` (`SharedValues::FUELED_BUILD_NUMBER`)
and `CFBundleShortVersion` (`SharedValues::SHORT_VERSION_STRING`).

Your Fastfile should use these values in a next step to set them to the project
accordingly (`set_app_versions_xcodeproj_ios` or `set_app_versions_plist_ios`).

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `project_path` <br/> `PROJECT_PATH` | The path to the project .xcodeproj |  |
| `bump_type` <br/> `VERSION_BUMP_TYPE` | The version to bump (`major`, `minor`, `patch`, or `none`) | `none`
| `disable_version_limit` <br/> `DISABLE_VERSION_LIMIT` | When true it skips the version limiting currently set for `1.x.x`+ versions | `false`       |
| `build_type` <br/> `BUILD_CONFIGURATION` | This is used to retrieve tag belonging to this build_type | `none`

#### `define_versions_react_native`

Sets the new version and build number as shared values, without setting them in the package.json
file or the projects themselves.

This action sets shared values for build number (`SharedValues::FUELED_BUILD_NUMBER`) and version
number (`SharedValues::SHORT_VERSION_STRING`). Your Fastfile should use these values in a next step
to set them to the project accordingly (`set_app_versions_plist_ios` and `set_app_versions_android`)
.

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `bump_type` <br/> `VERSION_BUMP_TYPE` | The version to bump (`major`, `minor`, `patch`, or `none`) | `none`
| `disable_version_limit` <br/> `DISABLE_VERSION_LIMIT` | When true it skips the version limiting currently set for `1.x.x`+ versions | `false`       |
| `build_type` <br/> `BUILD_CONFIGURATION` | This is used to retrieve tag belonging to this build_type | `none`

#### `generate_changelog`

Generate a changelog.

Changelog is made of commits between now, and the previous tag using the same build configuration.
When `paths` is given, only commits touching those paths are included (useful in a monorepo).

| Key & Env Var | Description                                                     | Default Value
|-----------------|-----------------------------------------------------------------|---|
| `build_config` <br/> `BUILD_CONFIGURATION` | The build configuration (eg: Debug)                             | `Debug` |
| `ticket_base_url` <br/> `TICKET_BASE_URL` | The base url for tickets (eg. https://linear.app/fueled/issue/) | `https://linear.app/fueled/issue/` |
| `paths` <br/> `FUELED_CHANGE_PATHS` | Only include commits touching these paths (eg: `["ios"]`) | |

#### `generate_secrets_ios`

Generate [ArkanaKeys](https://github.com/rogerluan/arkana) Package containing project secrets.

The generated package contains secrets based on the provided template and environment file. 

| Key & Env Var | Description                                                     | Default Value
|-----------------|-----------------------------------------------------------------|---|
| `template_file` <br/> `ARKANA_TEMPLATE_FILE` | Name/Path of Arkana template file                             | `.arkana.yml` |
| `environment_file` <br/> `ARKANA_ENVIRONMENT_FILE` | Name/Path of Arkana environment file | `.env.arkana_ci` |

#### `ensure_certificates`

Ensure iOS distribution certificates exist locally and on App Store Connect. This action checks if a distribution certificate exists on App Store Connect and in the local keychain. If not found, it creates a new certificate and installs it to the keychain.

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `key_id` <br/> `APP_STORE_CONNECT_KEY_ID` | App Store Connect Key ID (10-character string) | |
| `issuer_id` <br/> `APP_STORE_CONNECT_ISSUER_ID` | App Store Connect Issuer ID (UUID) | |
| `key_content` <br/> `APP_STORE_CONNECT_KEY_CONTENT` | App Store Connect private key content (p8 file content as string) | |
| `key_file_path` <br/> `APP_STORE_CONNECT_KEY_FILE` | Path to App Store Connect private key file (.p8) | |
| `keychain_name` <br/> `KEYCHAIN_NAME` | Keychain name to install certificates to | `login` |
| `keychain_password` <br/> `KEYCHAIN_PASSWORD` | Keychain password | |
| `signing_source` <br/> `SIGNING_SOURCE` | `app_store_connect`, or `repository` to only restore the encrypted certificate committed in `fastlane/certificates` and never call App Store Connect (see [Signing without App Store Connect](#user-content-signing-without-app-store-connect)) | `app_store_connect` |

#### `encrypt_certificate`

Encrypt an existing distribution certificate (`.p12`) into `fastlane/certificates`, in the same format `ensure_certificates` creates. Use it for certificates that aren't managed through App Store Connect, e.g. an enterprise (in-house) certificate kept in a password manager. Run it locally; if `CERTIFICATE_ENCRYPTION_KEY` isn't set, a new key is generated and copied to the clipboard.

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `p12_path` <br/> `CERTIFICATE_P12_PATH` | Path to the `.p12` file (certificate and private key) | |
| `p12_password` <br/> `CERTIFICATE_P12_PASSWORD` | Password of the `.p12` file (asked with hidden input if not set) | |
| `encryption_key` <br/> `CERTIFICATE_ENCRYPTION_KEY` | Encryption key for certificate storage (generated if not set) | |
| `certificate_name` <br/> `CERTIFICATE_NAME` | Certificate name for storage | `distribution` |
| `project_root` <br/> `PROJECT_ROOT` | Project root directory (for encrypted certificate storage) | current directory |

#### Signing without App Store Connect

Set `SIGNING_SOURCE=repository` to sign with a certificate and profile committed in the repository, e.g. for an enterprise (in-house) account:

1. Run `bundle exec fastlane run encrypt_certificate p12_path:"Enterprise.p12"` once. It asks for the `.p12` password with hidden input (or reads `CERTIFICATE_P12_PASSWORD`), so the password doesn't end up in your shell history. Commit `fastlane/certificates/distribution.p12.enc` and `fastlane/certificates/distribution.yaml`.
2. Commit the provisioning profile to `fastlane/profiles/`. It must be for the app's bundle ID and include the certificate from step 1; `ensure_provisioning_profiles` checks both.
3. Set `CERTIFICATE_ENCRYPTION_KEY` in your CI/CD secrets.

`ensure_certificates` and `ensure_provisioning_profiles` then restore and install them, locally and on CI/CD, without App Store Connect credentials.

#### `ensure_provisioning_profiles`

Ensure iOS provisioning profiles exist on App Store Connect and are installed locally. This action checks if a provisioning profile exists on App Store Connect for the given bundle ID and profile type. If not found, it creates a new profile and installs it to ~/Library/MobileDevice/Provisioning Profiles/. Supports multiple App Store Connect apps with the same bundle ID.

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `bundle_id` <br/> `BUNDLE_ID` | Bundle identifier (e.g., com.example.app) | |
| `profile_type` <br/> `PROVISIONING_PROFILE_TYPE` | Profile type (IOS_APP_STORE, IOS_APP_ADHOC, IOS_APP_DEVELOPMENT) | |
| `profile_name` <br/> `PROVISIONING_PROFILE_NAME` | Name for the provisioning profile (auto-generated if not provided) | |
| `certificate_id` <br/> `CERTIFICATE_ID` | Certificate ID to use (uses distribution certificate if not provided) | |
| `app_store_connect_app_id` <br/> `APP_STORE_CONNECT_APP_ID` | App Store Connect app ID (for multiple apps with same bundle ID) | |
| `key_id` <br/> `APP_STORE_CONNECT_KEY_ID` | App Store Connect Key ID (10-character string) | |
| `issuer_id` <br/> `APP_STORE_CONNECT_ISSUER_ID` | App Store Connect Issuer ID (UUID) | |
| `key_content` <br/> `APP_STORE_CONNECT_KEY_CONTENT` | App Store Connect private key content (p8 file content as string) | |
| `key_file_path` <br/> `APP_STORE_CONNECT_KEY_FILE` | Path to App Store Connect private key file (.p8) | |
| `signing_source` <br/> `SIGNING_SOURCE` | `app_store_connect`, or `repository` to install the profile committed in `fastlane/profiles` without calling App Store Connect | `app_store_connect` |
| `profile_path` <br/> `PROVISIONING_PROFILE_PATH` | Committed `.mobileprovision` used when `signing_source` is `repository` | the only `.mobileprovision` in `fastlane/profiles` |

#### `install_wwdr_certificate`

Pulls and adds the WWDR Apple Certificate to the given keychain

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `keychain_name` <br/> `KEYCHAIN_NAME` | The keychain name to install the certificates to | `login` |
| `keychain_password` <br/> `KEYCHAIN_PASSWORD` | The keychain password to install the certificates to | |

### `is_build_necessary`

Defines if the build is necessary by looking up changes since the last tag for the same build
configuration.<br/>
If the number of revisions between the last tag matching the given build configuration, and HEAD is
higher than 0, the action will return true.<br/>
When `paths` is given, only revisions touching those paths are counted (useful in a monorepo).

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `build_config` <br/> `BUILD_CONFIGURATION` | The build configuration (eg: Debug) | |
| `force_necessary` <br/> `FORCE_NECESSARY` | If the lane should continue, regardless of changes being made or not | `false` |
| `paths` <br/> `FUELED_CHANGE_PATHS` | Only count revisions touching these paths (eg: `["ios"]`) | |

#### `move_linear_tickets`

Automatically moves Linear tickets form a state to another one, for a specific team and a set of
labels (comma separated). If any of the parameter is not provided, the action will emit a warning
and be skipped.

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `linear_api_key` <br/> `FUELED_LINEAR_API_KEY` | The Linear API key | |
| `linear_team_id` <br/> `FUELED_LINEAR_TEAM_ID` | The Linear Team ID | |
| `from_state` <br/> `FUELED_LINEAR_FROM_STATE` | The state ID to issues should be moved from | |
| `to_state` <br/> `FUELED_LINEAR_TO_STATE` | The state ID to issues should be moved to | |
| `labels` <br/> `FUELED_LINEAR_LABELS` | The label IDs of the tickets to filter with (comma separated for multiple) | |

#### `set_app_versions_android`

Update the Android app version using the passed parameters.

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `short_version_string` | The short version string (eg: 0.2.6) | `SharedValues::SHORT_VERSION_STRING` |
| `build_number` <br/> `BUILD_NUMBER` | The build number (eg: 625) | `SharedValues::FUELED_BUILD_NUMBER` |

#### `set_app_versions_flutter`

Update the pubspec.yaml file with the passed short version, build number, and build configuration.

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `build_config` <br/> `BUILD_CONFIGURATION` | The build configuration (eg: Debug) | |
| `short_version_string` | The short version string (eg: 0.2.6) | `SharedValues::SHORT_VERSION_STRING` |
| `build_number` | The build number (eg: 625) | `SharedValues::FUELED_BUILD_NUMBER` |

#### `set_app_versions_plist_ios`

Update the iOS app versions in the plist file (`CFBundleVersion` & `CFShortBundleVersion`) using the
passed parameters. Note that an export method of `app-store` will trim the `CFBundleVersion` to only
contain the build number.

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `project_path` <br/> `PROJECT_PATH` | The path to the project .xcodeproj |  |
| `build_config` <br/> `BUILD_CONFIGURATION` | The build configuration (eg: Debug) | |
| `short_version_string` | The short version string (eg: 0.2.6) | `SharedValues::SHORT_VERSION_STRING` |
| `build_number` <br/> `BUILD_NUMBER` | The build number (eg: 625) | `SharedValues::FUELED_BUILD_NUMBER` |
| `export_method` <br/> `EXPORT_METHOD` | The build export method (eg: app-store) | |

#### `set_app_versions_xcodeproj_ios`

Update the iOS app versions in the xcodeproj (`CFBundleVersion` & `CFShortBundleVersion`) using the
passed parameters. Note that an export method of `app-store` will trim the `CFBundleVersion` to only
contain the build number.

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `project_path` <br/> `PROJECT_PATH` | The path to the project .xcodeproj |  |
| `build_config` <br/> `BUILD_CONFIGURATION` | The build configuration (eg: Debug) | |
| `short_version_string` | The short version string (eg: 0.2.6) | `SharedValues::SHORT_VERSION_STRING` |
| `build_number` <br/> `BUILD_NUMBER` | The build number (eg: 625) | `SharedValues::FUELED_BUILD_NUMBER` |
| `export_method` <br/> `EXPORT_METHOD` | The build export method (eg: app-store) | |

### `check_code_coverage_ios`

Check how much of your code is covered by unit tests.

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `code_coverage_config_file_path` | The path of the code coverage config file, the structure of this file is created by Fueled |  |
| `result_bundle_file_path` | The result bundle file path (xcresult) | |
| `minimum_code_coverage_percentage` | The minimum code coverage percentage accepted (eg: 64.5) | 80 |

### `generate_code_coverage_reports_ios`

Generate code coverage reports and return the path of the generated file.

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `code_coverage_config_file_path` | The path of the code coverage config file, the structure of this file is created by Fueled |  |
| `result_bundle_file_path` | The result bundle file path (xcresult) | |
| `minimum_code_coverage_percentage` | The minimum code coverage percentage accepted (eg: 64.5) | 80 |


#### `use_git_credential_store`

Store your git credential in the git credential store (~/.git-credentials)

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `git_token` <br/> `GIT_TOKEN` | The git token that will be stored | |
| `git_user_name` <br/> `GIT_USER_NAME` | The git username that will be stored | |
| `git_host` <br/> `GIT_HOST` | The host of your git repository | |

#### `tag`

Tag the version using the following pattern : `v[short_version]#[build_number]-[build_config]`

Note that tagging happens only on CI

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `build_config` <br/> `BUILD_CONFIGURATION` | The build configuration (eg: Debug) | |
| `short_version_string` | The short version string (eg: 0.2.6) | `SharedValues::SHORT_VERSION_STRING` |
| `build_number` <br/> `BUILD_NUMBER` | The build number (eg: 625) | `SharedValues::FUELED_BUILD_NUMBER` |

#### `upload_to_app_center`

Upload the given file to app center. You need to pass custom distribution groups to properly target
audiences. Note that it only runs on CI.

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `api_token` <br/> `AC_API_TOKEN` | The API Token to interact with AppCenter APIs | |
| `owner_name` <br/> `AC_OWNER_NAME` | The owner/organization name in AppCenter | `Fueled` |
| `app_name` <br/> `AC_APP_NAME` | The app name as set in AppCenter | |
| `file_path` | The path to the your app file | `Helper::FueledHelper.default_output_file` |
| `mapping` | The path to the your Android app mapping file | |
| `dsym` | The path to the your iOS app dysm file | |
| `groups` <br/> `AC_DISTRIBUTION_GROUPS` | A comma separated list of distribution groups | |
| `notify_testers` <br/> `AC_NOTIFY_TESTERS` | Should the testers be notified | |
| `changelog` | The changelog for this release | |

#### `upload_to_app_store`

Upload the given file to the AppStore (TestFlight)
This action uses an application specific password. Note that it only runs on CI.

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `file_path` | The path to the your app file | `Helper::FueledHelper.default_output_file` |
| `username` <br/> `TESTFLIGHT_USERNAME` | The app name as set in AppCenter | |
| `password` <br/> `TESTFLIGHT_APP_SPECIFIC_PASSWORD` | The AppleId app specific password | |
| `target_platform` | The target platform (`macos` | `ios` | `appletvos`) | `ios` |

#### `upload_to_test_fairy_ios`
#### `upload_to_test_fairy_android`

Upload the given file to TestFairy. This action uses an API Key. Note that it only runs on CI.

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `api_key` | The upload API token to interact with<br/>TestFairy APIs | |
| `ipa` (iOS) <br/> `apk` (Android) | The path to the your app file | |
| `comment` <br/> | The changelog for this release | `Actions.lane_context[`<br/>&nbsp;&nbsp;&nbsp;&nbsp;`SharedValues::CHANGELOG_MARKDOWN_PUBLIC]` |
| `dsym` (iOS) <br/> `mapping` (Android) | The path to your IPA dsym/APK mapping file | |

#### `formatting_checks_flutter`

Check the formatting of the code using `flutter format`

#### `generate_files_flutter`

Performs code generation

| Key & Env Var | Description | Default Value
|-----------------|--------------------|---|
| `build_variant` | The build variant used for generating files | `debug` |

#### `unit_tests_flutter`

Run unit tests and check code coverage

#### `integration_tests_flutter`

Run integration tests

## Issues and Feedback

For any other issues and feedback about this plugin, please submit it to this repository.

## Troubleshooting

If you have trouble using plugins, check out
the [Plugins Troubleshooting](https://docs.fastlane.tools/plugins/plugins-troubleshooting/) guide.

## Using _fastlane_ Plugins

For more information about how the `fastlane` plugin system works, check out
the [Plugins documentation](https://docs.fastlane.tools/plugins/create-plugin/).

## About _fastlane_

_fastlane_ is the easiest way to automate beta deployments and releases for your iOS and Android
apps. To learn more, check out [fastlane.tools](https://fastlane.tools).