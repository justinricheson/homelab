#!/bin/sh
# Auto-start Technitium SSO while keeping ?local=1 for local recovery login.
# Upstream declined this option: https://github.com/TechnitiumSoftware/DnsServer/issues/1973
# Patch the JS bundled in the pinned image at pod startup so the repo does not
# carry copies of upstream files. Fail startup if upstream changes the anchors.
set -eu

source_dir=/opt/technitium/dns/www/js
target_dir=/patched-js

# Technitium 15.6.2 removes query parameters before it checks the session.
# Keep ?local=1 available for a direct local login when SSO is unavailable.
awk '
  /window\.history\.replaceState\(null, / && index($0, "window.location.pathname);") {
    sub(/window\.location\.pathname\);/, "window.location.pathname + window.location.search);")
    found++
  }
  { print }
  END { if (found != 1) exit 1 }
' "$source_dir/auth.js" > "$target_dir/auth.js"

# Redirect only on initial login. SSO callbacks with an error and explicit
# logouts call showPageLogin without autoLogin, so they stay on the login page.
awk '
  /if \(responseJSON\.ssoEnabled\)/ {
    if (getline next_line <= 0 || next_line !~ /\$\("#divLoginSso"\)\.show\(\);/) exit 1
    print "            if (responseJSON.ssoEnabled) {"
    print "                $(\"#divLoginSso\").show();"
    print "                if (autoLogin && new URLSearchParams(window.location.search).get(\"local\") !== \"1\") {"
    print "                    window.location.replace(\"sso/login\");"
    print "                    return;"
    print "                }"
    print "            }"
    found++
    next
  }
  { print }
  END { if (found != 1) exit 1 }
' "$source_dir/main.js" > "$target_dir/main.js"

test -s "$target_dir/auth.js"
test -s "$target_dir/main.js"
