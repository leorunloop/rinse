//
//  Bridging.h — SwiftUI 壳调用 Rust 的唯一入口。
//
//  只 include 手写的 C 头文件，不链接任何 Rust 类型；跨语言只传 UTF-8 JSON 字符串。
//

#include "../../crates/rinse-ffi/include/rinse.h"