# Third-party code

## xterm.js and its fit addon

`app/web/xterm.js`, `app/web/xterm.css` and `app/web/addon-fit.js` are from [xterm.js](https://github.com/xtermjs/xterm.js), under the MIT License:

```
Copyright (c) 2014 The xterm.js authors. All rights reserved.
Copyright (c) 2012-2013, Christopher Jeffrey (MIT License)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

## Rust crates

The programs are built from the crates listed in `Cargo.lock` and `app/src-tauri/Cargo.lock`, among them [Tauri](https://github.com/tauri-apps/tauri), [portable-pty](https://github.com/wezterm/wezterm), [ureq](https://github.com/algesten/ureq) and [serde_json](https://github.com/serde-rs/json). Each is under its own license, mostly MIT or Apache 2.0; `cargo metadata` lists them.

## The model

The model `agent-terminal` is [Qwen3.5-0.8B](https://huggingface.co/Qwen/Qwen3.5-0.8B) (Apache License 2.0, by the Qwen team) with a LoRA trained for this terminal and merged in. Part of its training data are answers written by [Qwen3.5-27B](https://huggingface.co/Qwen/Qwen3.5-27B-GPTQ-Int4) (Apache License 2.0). How it was trained is in `model/`.
