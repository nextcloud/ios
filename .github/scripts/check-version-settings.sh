#!/usr/bin/env bash
# SPDX-FileCopyrightText: Nextcloud GmbH
# SPDX-FileCopyrightText: 2026 Marino Faggiana
# SPDX-License-Identifier: GPL-3.0-or-later

# The app and every extension must ship the same version and build, so both are set only
# in the project-level build settings (PBXProject "Nextcloud", Debug and Release).
# This fails when a target sets its own value, a Brand plist hard-codes one,
# or the project's Debug and Release values differ.
# The test targets never ship, so they may keep their own values.

set -euo pipefail

project="Nextcloud.xcodeproj/project.pbxproj"
allowed_owners='^(PBXProject "Nextcloud"|PBXNativeTarget "NextcloudUITests"|PBXNativeTarget "NextcloudIntegrationTests")$'
status=0

# First pass maps each build configuration to the list that owns it;
# the second reports every version or build setting outside the allowed lists.
awk -v allowed="$allowed_owners" '
    FNR == NR {
        if ($0 ~ /\/\* Build configuration list for .* \*\/ = \{$/) {
            owner = $0
            sub(/.*Build configuration list for /, "", owner)
            sub(/ \*\/ = \{$/, "", owner)
        } else if (owner != "" && $0 ~ /buildConfigurations = \(/) {
            inList = 1
        } else if (inList && $0 ~ /\);/) {
            inList = 0
            owner = ""
        } else if (inList) {
            ownerOf[$1] = owner
        }
        next
    }
    /^\t\t[0-9A-F]+ \/\* .* \*\/ = \{$/ {
        id = $1
    }
    /^\t\t\t\t(CURRENT_PROJECT_VERSION|MARKETING_VERSION) = / {
        key = $1
        value = $3
        sub(/;$/, "", value)
        if (ownerOf[id] ~ /^PBXProject "Nextcloud"$/) {
            if ((key in projectValue) && projectValue[key] != value) {
                printf "error: %s differs between the project Debug and Release settings (%s, %s)\n", key, projectValue[key], value
                failed = 1
            }
            projectValue[key] = value
        } else if (ownerOf[id] !~ allowed) {
            printf "error: %s is set on %s; set it only in the project-level build settings\n", key, ownerOf[id]
            failed = 1
        }
    }
    END { exit failed }
' "$project" "$project" || status=1

# A plist may leave the keys out (generated Info.plist) or use the build setting variables.
for plist in Brand/*.plist; do
    awk -v plist="$plist" '
        /<key>CFBundleVersion<\/key>/ { expected = "$(CURRENT_PROJECT_VERSION)"; key = "CFBundleVersion"; next }
        /<key>CFBundleShortVersionString<\/key>/ { expected = "$(MARKETING_VERSION)"; key = "CFBundleShortVersionString"; next }
        expected != "" {
            value = $0
            gsub(/^[ \t]*<string>|<\/string>[ \t]*$/, "", value)
            if (value != expected) {
                printf "error: %s sets %s to \"%s\"; use %s\n", plist, key, value, expected
                failed = 1
            }
            expected = ""
        }
        END { exit failed }
    ' "$plist" || status=1
done

if [ "$status" -eq 0 ]; then
    echo "Version and build are set only at project level."
fi

exit "$status"
