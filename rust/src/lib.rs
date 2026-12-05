//! OxygenCode Rust 核心层(占位工程)。
//!
//! 计划能力(M5 里程碑,经 flutter_rust_bridge v2 暴露给 Dart):
//! - 内容搜索:ripgrep 风格的多线程文件内容 grep(Grep 工具后端)
//! - glob 文件模式匹配(Glob 工具后端)
//! - 行级 diff(LCS 算法,供编辑对比与"查看改动"视图)
//! - token 数量估算(上下文窗口管理)
//! - 大文件分块读写与摘要哈希
//!
//! M2 里程碑先用 Dart 实现同等逻辑,Rust 版本就绪后无缝替换。

/// 占位函数:验证 Rust 工具链联通性。
pub fn ping() -> String {
    "oxygencode-rust ready".to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ping_works() {
        assert_eq!(ping(), "oxygencode-rust ready");
    }
}
