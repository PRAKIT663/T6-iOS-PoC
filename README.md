# T6 iOS PoC

Feasibility tests for running [tekken6-nx](https://github.com/xsaja/tekken6-nx) on iPhone. No game file, no game code: it cannot play the game.

- `engine/ppc-tests.tar.xz`: 170,445 PowerPC instruction tests of xenia-canary (BSD, results recorded on an Xbox 360), translated to C++ by tekken6-nx's code generator.
- `engine/`, `app/`: the test app. Touch control geometry: NX2Apple `TouchPadGeometry.swift`, `TouchLayout.swift` (MIT), fetched at build time.
- `patches/sdk-ios.patch`: from trishatiqui1224-ai/fnc-ios (Apache-2.0), for the ReXGlue SDK (BSD-3-Clause).
- `patches/plume_apple_ios.mm`: plume (MIT) for UIKit.

Licence of the parts from tekken6-nx: GPL-3.0; the SDK BSD-3-Clause.
