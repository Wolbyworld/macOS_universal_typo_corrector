#!/bin/bash
# Exercise both release modes in a disposable directory with no real signing tools.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
fixture="$(mktemp -d "${TMPDIR:-/tmp}/typo-preflight.XXXXXXXX")"
trap 'rm -rf -- "$fixture"' EXIT
mkdir -p "$fixture/bin" "$fixture/Config"
# Replace absolute tool references in this copy only. Production accepts no overrides.
sed -E 's#/usr/bin/(security|xcrun|xcodebuild)#\1#g' release.sh > "$fixture/release.sh"
cd "$fixture"
export PATH="$PWD/bin:/usr/bin:/bin"
export DEVELOPMENT_TEAM=FIXTURE123 NOTARY_PROFILE='fixture profile'
export public_fixture="$(printf '%043d=' 0)"
/usr/bin/plutil -create xml1 Config/Info.plist
/usr/bin/plutil -insert SUPublicEDKey -string "$public_fixture" Config/Info.plist

cat > bin/fake <<'SH'
#!/bin/bash
set -eu
tool="${0##*/}"
case "$tool" in
    git) [[ "$*" == 'status --porcelain --untracked-files=normal' ]]; exit ;;
    security)
        echo identity >> calls
        [[ "$*" == 'find-identity -v -p codesigning' ]]
        echo '1) MOCK "Apple Development: Sample (FIXTURE123)"'
        echo '2) MOCK "Developer ID Application: Sample (OTHER12345)"'
        if [[ "$scenario" != wrong-team ]]; then
            echo '3) MOCK "Developer ID Application: Sample (FIXTURE123)"'
        fi
        [[ "$scenario" != identity-error ]] ;;
    xcodebuild)
        if [[ " $* " != *" -resolvePackageDependencies "* ]]; then
            echo archive >> calls
            exit 99
        fi
        echo resolve >> calls
        [[ " $* " == *" -onlyUsePackageVersionsFromResolvedFile "* ]]
        while [[ "$1" != -clonedSourcePackagesDirPath ]]; do shift; done
        dest="$2/artifacts/sparkle/Sparkle/bin"
        mkdir -p "$dest"
        cp bin/fake "$dest/generate_keys"
        if [[ "$scenario" != missing-signer ]]; then cp bin/fake "$dest/sign_update"; fi ;;
    generate_keys)
        [[ "$#" == 1 && "$1" == -p ]]
        echo lookup >> calls
        echo 'private-diagnostic' >&2
        if [[ "$scenario" == mismatch ]]; then echo wrong; else echo "$public_fixture"; fi
        [[ "$scenario" != locked ]] ;;
    xcrun)
        [[ "$#" == 6 && "$1" == notarytool && "$2" == history && "$3" == --keychain-profile &&
           "$4" == 'fixture profile' && "$5" == --output-format && "$6" == plist ]]
        echo history >> calls
        echo private-history
        echo private-diagnostic >&2
        [[ "$scenario" != unauthorized ]] ;;
    *) exit 98 ;;
esac
SH
chmod +x bin/fake
for tool in security xcrun xcodebuild git; do ln -s fake "bin/$tool"; done

check_case() {
    local scenario="$1" expected="$2" result=0 output
    shift 2
    : > calls
    output="$(scenario="$scenario" /bin/bash release.sh "$@" 2>&1)" || result=$?
    if [[ "$(paste -sd, calls)" != "$expected" ||
          "$output" == *private-* || "$output" == *FIXTURE123* ||
          "$output" == *"$public_fixture"* || "$output" == *'fixture profile'* ]]; then
        echo "Wrong call order or disclosed metadata in $scenario" >&2
        exit 1
    fi
    if [[ "$scenario" == success ]]; then
        [[ "$result" == 0 && "$output" == 'Release preflight passed.'* ]]
    else
        [[ "$result" != 0 ]]
    fi
}
check_case unknown '' --unknown
check_case wrong-team identity --preflight
check_case identity-error identity
check_case missing-signer identity,resolve --preflight
check_case locked identity,resolve,lookup --preflight
check_case mismatch identity,resolve,lookup
check_case unauthorized identity,resolve,lookup,history
check_case success identity,resolve,lookup,history --preflight
# The full release gets as far as the mock archive only after all checks pass.
check_case stop-at-archive identity,resolve,lookup,history,archive
echo 'Release preflight fixtures passed.'
