#!/bin/zsh
# Собирает приложение и отправляет его в App Store Connect через аккаунт в Xcode.
# Перед каждой новой отправкой увеличь CURRENT_PROJECT_VERSION: номера сборок не повторяются.
# С аргументом (путь к готовому .xcarchive) сборку пропускает.
set -eu
cd "${0:A:h}/.."
work=$(mktemp -d)
archive=${1:-$work/Hatshy.xcarchive}
if (( $# == 0 )); then
  xcodegen generate -q
  xcodebuild archive -quiet -project Diktovka.xcodeproj -scheme Diktovka -destination 'generic/platform=iOS' \
    -archivePath $archive -derivedDataPath build-device -allowProvisioningUpdates
fi
# onnxruntime собран для iOS 18, а в его Info.plist осталось 13.0, и Apple такую сборку отклоняет.
# Подпись при этом ломается, но экспорт подписывает всё заново.
framework=$archive/Products/Applications/Diktovka.app/Frameworks/onnxruntime.framework
minos=$(vtool -show-build $framework/onnxruntime | awk '/minos/ {print $2; exit}')
plutil -replace MinimumOSVersion -string $minos $framework/Info.plist
cat > $work/export.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>upload</string>
<key>signingStyle</key><string>automatic</string>
<key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
P
xcodebuild -exportArchive -archivePath $archive -exportPath $work/export -exportOptionsPlist $work/export.plist -allowProvisioningUpdates
