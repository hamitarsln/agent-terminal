//! The model inside the program: llama.cpp, the model file fetched once from Hugging Face, and the answer grammar.
//! No server: each sentence loads the file (mapped, so the second time it is in memory) and answers in about half a second.
use llama_cpp_2::context::params::LlamaContextParams;
use llama_cpp_2::llama_backend::LlamaBackend;
use llama_cpp_2::llama_batch::LlamaBatch;
use llama_cpp_2::model::params::LlamaModelParams;
use llama_cpp_2::model::LlamaModel;
use llama_cpp_2::sampling::LlamaSampler;
use sha2::{Digest, Sha256};
use std::io::{Read, Write};
use std::num::NonZeroU32;
use std::path::PathBuf;
use std::time::Duration;

/// Round 8, 4-bit, in the GGUF format of the llama.cpp this crate builds (newer llama.cpp reads it too).
/// A pinned commit and hash: a new model comes with a new program, and a new file name, since the size alone cannot tell rounds apart.
const FILE: &str = "agent-terminal-0.8b-r8-Q4_K_M.gguf";
const URL: &str = "https://huggingface.co/hamitta/agent-terminal-0.8b/resolve/ad27e156b5bd3b15894a1c03b77e280f021249f7/agent-terminal-0.8b-Q4_K_M.gguf";
const SHA256: &str = "d884e906c16e02484045ac9521102aa3c385fb3a05a7e78a46f16e9aa8e1133b";
/// Files of earlier rounds, removed once the new one is in place.
const OLD: &[&str] = &["agent-terminal-0.8b-Q4_K_M.gguf"];
const SIZE: u64 = 541_910_208;

/// Metal on Apple silicon (always built in on macOS); Intel Macs, untested with Metal, stay on the CPU, like Linux.
const GPU_LAYERS: u32 = if cfg!(all(target_os = "macos", target_arch = "x86_64")) { 0 } else { 999 };

pub fn path(home: &str) -> PathBuf { PathBuf::from(format!("{home}/.local/share/agent-terminal/models/{FILE}")) }

/// The model file, fetched if it is not there yet. Progress goes to stderr, so the shell glue shows it.
pub fn fetch(home: &str) -> Result<PathBuf, String> {
    let p = path(home);
    if std::fs::metadata(&p).is_ok_and(|m| m.len() == SIZE) { return Ok(p) }
    let dir = p.parent().expect("a folder");
    std::fs::create_dir_all(dir).map_err(|e| format!(" ({e})"))?;
    let part = p.with_extension("part");
    eprintln!("agent-terminal: fetching the model once, {} MB, to {}", SIZE / 1_000_000, p.display());
    let agent: ureq::Agent = ureq::Agent::config_builder().timeout_connect(Some(Duration::from_secs(30))).build().into();
    let mut res = agent.get(URL).call().map_err(|e| format!(" ({e})"))?;
    let mut body = res.body_mut().as_reader();
    let mut out = std::fs::File::create(&part).map_err(|e| format!(" ({e})"))?;
    let (mut hash, mut got, mut buf, mut shown) = (Sha256::new(), 0u64, vec![0u8; 1 << 16], 0);
    loop {
        let n = body.read(&mut buf).map_err(|e| format!(" ({e})"))?;
        if n == 0 { break }
        hash.update(&buf[..n]);
        out.write_all(&buf[..n]).map_err(|e| format!(" ({e})"))?;
        got += n as u64;
        let pct = (got * 100 / SIZE).min(100);
        if pct >= shown + 5 { shown = pct; eprint!("\ragent-terminal: {pct}%"); }
    }
    eprintln!();
    let sum: String = hash.finalize().iter().map(|b| format!("{b:02x}")).collect();
    if got != SIZE || sum != SHA256 {
        let _ = std::fs::remove_file(&part);
        return Err(format!(" (the download is not the expected file: {got} bytes, sha256 {sum})"));
    }
    std::fs::rename(&part, &p).map_err(|e| format!(" ({e})"))?;
    for o in OLD { let _ = std::fs::remove_file(dir.join(o)); }
    Ok(p)
}

/// One answer line for the prompt, limited to the grammar when there is one. Greedy: the same input gives the same line.
pub fn answer(home: &str, prompt: &str, grammar: Option<&str>) -> Result<String, String> {
    let e = |x: &dyn std::fmt::Display| format!(" ({x})");
    let file = fetch(home)?;
    // llama.cpp and ggml talk on stderr; AT_DEBUG keeps it
    if std::env::var_os("AT_DEBUG").is_none() { llama_cpp_2::send_logs_to_tracing(llama_cpp_2::LogOptions::default().with_logs_enabled(false)) }
    let backend = LlamaBackend::init().map_err(|x| e(&x))?;
    let model = LlamaModel::load_from_file(&backend, &file, &LlamaModelParams::default().with_n_gpu_layers(GPU_LAYERS)).map_err(|x| e(&x))?;
    let vocab = model.vocab();
    let toks = vocab.tokenize(prompt.as_bytes(), false, false);
    if toks.is_empty() || toks.len() > 4000 { return Err(" (the prompt is empty or too long)".into()) }
    let n = toks.len() as u32 + 48;
    let params = LlamaContextParams::default().with_n_ctx(NonZeroU32::new(n)).with_n_batch(n);
    let mut ctx = model.new_context(&backend, params).map_err(|x| e(&x))?;
    let mut batch = LlamaBatch::new(toks.len(), 1);
    for (i, t) in toks.iter().enumerate() { batch.add(*t, i as i32, &[0], i + 1 == toks.len()).map_err(|x| e(&x))? }
    ctx.decode(&mut batch).map_err(|x| e(&x))?;
    let mut chain = vec![];
    if let Some(g) = grammar { chain.push(LlamaSampler::grammar(&model, g, "root").map_err(|x| e(&x))?) }
    chain.push(LlamaSampler::greedy());
    let mut sampler = LlamaSampler::chain_simple(chain);
    let (mut out, mut pos) = (Vec::new(), toks.len() as i32);
    for _ in 0..40 {
        let t = sampler.sample(&ctx, batch.n_tokens() - 1);
        if vocab.is_eog(t) { break }
        out.extend(vocab.token_to_piece(t, false, None));
        if out.contains(&b'\n') { break }
        batch.clear();
        batch.add(t, pos, &[0], true).map_err(|x| e(&x))?;
        pos += 1;
        ctx.decode(&mut batch).map_err(|x| e(&x))?;
    }
    Ok(String::from_utf8_lossy(&out).split('\n').next().unwrap_or("").to_string())
}
