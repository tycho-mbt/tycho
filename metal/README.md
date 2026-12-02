# laplaceliu/tycho_metal

L0 native Apple Metal bindings for Tycho (macOS & iOS).

Uses pure C99 `dlopen` + `libobjc.A.dylib` (`objc_msgSend`) against
`Metal.framework`, `QuartzCore.framework`, and `Foundation.framework` so that
every native target (macOS, Linux, Windows) compiles cleanly with zero
Objective-C compiler flags and zero `-framework` linker flags.
