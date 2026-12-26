// Learn more about moon.mod configuration:
// https://docs.moonbitlang.com/en/latest/toolchain/moon/module.html
//
// To add a dependency, run this command in your terminal:
//   moon add moonbitlang/x
//
// Or manually declare it in `import`, for example:
// import {
//   "moonbitlang/x@0.4.6",
// }

name = "lxb7894561230-code/scancheck"

version = "0.1.0"

readme = "README.mbt.md"

repository = "https://github.com/lxb7894561230-code/scancheck"

license = "Apache-2.0"

keywords = [ "pcd", "point-cloud", "quality", "coordinate-frame" ]

preferred_target = "native"

description = "Independent point-cloud coordinate-frame and metric intake checks using explicit acceptance contracts"

import {
  "czm657/moonpcd@0.1.0",
  "moonbitlang/x@0.5.10",
}
