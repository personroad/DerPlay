# Build001 source build

`python3 Tools/generate_project.py` generates the one DerPlay app and Widget project. Build with `xcodebuild -project DerPlay.xcodeproj -scheme DerPlay -configuration Release -sdk iphoneos -destination generic/platform=iOS -derivedDataPath build/source CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build`.

Package with `bash Tools/package_unsigned_ipa.sh build/source/Build/Products/Release-iphoneos/DerPlay.app build/artifacts SHA256.txt`. CarLink native path is optional; run `bash Tools/build_carlink_direct.sh` before generation if required and Rust iOS target is installed.

No legacy native-provider framework, prebuilt installation or rollback target is part of this build.
