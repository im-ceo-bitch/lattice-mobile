#!/bin/bash
set -euo pipefail
: "${DEVELOPER_DIR:?}" "${RUN_DIR:?}" "${CACHE_DIR:?}" "${BUILD_NUMBER:?}" "${PROFILE_UUID:?}"
xcodebuild -project iumrahBusiness.xcodeproj -scheme iumrahBusiness \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$CACHE_DIR/DerivedData" -clonedSourcePackagesDirPath "$CACHE_DIR/SourcePackages" \
  -archivePath "$RUN_DIR/iumrahBusiness.xcarchive" \
  DEVELOPMENT_TEAM=HVT4U96286 CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY='Apple Distribution' \
  PROVISIONING_PROFILE_SPECIFIER="$PROFILE_UUID" ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" MARKETING_VERSION=1.0.0 \
  COMPILATION_CACHE_ENABLE_CACHING=YES COMPILATION_CACHE_ENABLE_DIAGNOSTIC_REMARKS=YES \
  COMPILATION_CACHE_CAS_PATH="$CACHE_DIR/CompilationCache.noindex" -showBuildTimingSummary archive
