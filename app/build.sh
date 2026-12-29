#!/bin/zsh -e
# Builds "Agent Terminal.app" next to this file. Needs only the Xcode command line tools.
here=${0:A:h}; cd $here                     # $0 is resolved before the cd, so any path to this file works
rm -rf -- 'Agent Terminal.app'
mkdir -p 'Agent Terminal.app/Contents/MacOS' 'Agent Terminal.app/Contents/Resources'
swiftc -O -o 'Agent Terminal.app/Contents/MacOS/AgentTerminal' main.swift -framework Cocoa -framework WebKit
cp -R web icon.icns 'Agent Terminal.app/Contents/Resources/'
sed "s|@PROJECT@|${here:h}|" Info.plist > 'Agent Terminal.app/Contents/Info.plist'
codesign --force --deep -s - 'Agent Terminal.app'
print "built: $here/Agent Terminal.app"
