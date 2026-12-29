-- Unit tests for inline technical expressions, CE-1..CE-18, SC-12, and SC-16.

return function(test, eq, smart, mods)
  local classify = mods.classify

  test("code: inline backtick code inside prose still unwraps normally", function()
    local raw = table.concat({
      "Call `unwrap.smart_copy(text, opts)` to unwrap wrapped",
      "lines while preserving `foo_bar = baz` cleanly.",
    }, "\n")
    eq(
      smart(raw, { cols = 58 }),
      "Call `unwrap.smart_copy(text, opts)` to unwrap wrapped lines while preserving `foo_bar = baz` cleanly."
    )
  end)

  test("regression SC-12: selected text and both reconstructed bullet layouts", function()
    local left = "14 种易与 URL 重叠的 Unix 目录后缀（含 /lib/utils.lua、/dev/guide、/src/utils.lua、/docs/guide 等）：贴边折行（正文"
    local right = "cols=44/nil、列表 cols=46/nil）全部恢复为完整 URL；短 URL（https://example.com）下全部保持两行。"
    local next_item = "• 9 种严格本地前缀（含 /Users/test/file.txt、~/、./、../、/System/ 等）：所有宽度下均保持与 URL 分行。"
    for _, opt in ipairs({ {}, { cols = 124 }, { cols = 131 } }) do
      eq(smart(left .. "\n      " .. right, opt), left .. " " .. right)
      for _, pad in ipairs({ "", "  " }) do
        local raw = "    • " .. left .. "\n    " .. pad .. right .. "\n    " .. next_item
        eq(smart(raw, opt), "• " .. left .. " " .. right .. "\n" .. next_item)
      end
    end
  end)

  test("regression SC-12: unquoted inline setting and path-valued parameter vs code/commands", function()
    local left = "请留意下一项中的设置是否会影响换行，正文"
    eq(smart(left .. "\nlayout.width=80 时恢复原样。", { cols = 44 }), left .. " layout.width=80 时恢复原样。")
    eq(smart("- " .. left .. "\n  timeout=30，随后检查结果。"), "- " .. left .. " timeout=30，随后检查结果。")
    eq(smart("1. 这组对照（正文\nwrap=auto、列表为手动）有效。"), "1. 这组对照（正文 wrap=auto、列表为手动）有效。")

    local pleft = "你可以先把输出目录临时设置成"
    local praw = pleft .. "\n target=/var/tmp/export，然后再运行一次验\n 证命令。"
    local pexp = pleft .. " target=/var/tmp/export，然后再运行一次验证命令。"
    for _, opt in ipairs({ {}, { cols = 42 } }) do
      eq(smart(praw, opt), pexp)
      for _, cmd in ipairs({
        "PATH=/usr/bin", "target=/var/tmp/export", 'target=/tmp/out echo "输出"',
        'PATH=/usr/bin sh -c "echo 中文"', "target=/tmp/data # 中文注释",
      }) do
        local input = pleft .. "\n " .. cmd
        eq(smart(input, opt), input)
      end
    end

    local guard_left = "请留意下一项中的设置是否会影响换行（正文"
    for _, right in ipairs({
      'title = "中文字符串）"', 'obj.name="中文"', 'x=1 -- 中文注释）',
      'PATH=/usr/bin', 'LEVEL=2 echo "示例）"', 'git commit -m "中文）"', 'cols=44\nrows=20',
    }) do
      for _, prefix in ipairs({ "", "- " }) do
        local raw = prefix .. guard_left .. "\n  " .. right
        eq(smart(raw, { cols = 42 }), raw)
      end
    end
    local after_list = "- 这是一条独立的列表项（已说明）\nwidth=80 表示正文的列宽。"
    eq(smart(after_list, { cols = 30 }), after_list)
    local fence = "```\n" .. guard_left .. "\n  width=80、列表自动）生效。\n```"
    eq(smart(fence, { cols = 42 }), fence)
  end)

  test("regression Layer 1: inline function calls at w=42 and classify false positives", function()
    eq(
      smart("如果看到日志中出现函数调用\nprint(value)，请确认调试变量是否已经初始化", { cols = 42 }),
      "如果看到日志中出现函数调用 print(value)，请确认调试变量是否已经初始化"
    )
    eq(
      smart("- 如果看到日志中出现函数调用\n  print(value)，请确认调试变量是否已经初始化", { cols = 42 }),
      "- 如果看到日志中出现函数调用 print(value)，请确认调试变量是否已经初始化"
    )
    eq(
      smart("1. 如果看到日志中出现函数调用\n   print(value)，请确认调试变量是否已经初始化", { cols = 42 }),
      "1. 如果看到日志中出现函数调用 print(value)，请确认调试变量是否已经初始化"
    )
    eq(
      smart("请先在模块顶部加载核心插件\nrequire(\"foo\")，请确认依赖路径是否正确。", { cols = 42 }),
      "请先在模块顶部加载核心插件 require(\"foo\")，请确认依赖路径是否正确。"
    )
    eq(
      smart("当浏览器窗口触发调试回调\nconsole.log(x) 时会输出当前的视口宽度。", { cols = 42 }),
      "当浏览器窗口触发调试回调 console.log(x) 时会输出当前的视口宽度。"
    )
    eq(smart("如果看到日志中出现函数调用：\nprint(value)", { cols = 42 }), "如果看到日志中出现函数调用：\nprint(value)")
    eq(smart("请留意下一项中的设置是否会影响换行（正文\n  print(\"中文）\")", { cols = 42 }), "请留意下一项中的设置是否会影响换行（正文\n  print(\"中文）\")")
    eq(smart("请留意下一项中的设置是否会影响换行（正文\n  x=1; print(\"输出）\")", { cols = 42 }), "请留意下一项中的设置是否会影响换行（正文\n  x=1; print(\"输出）\")")
    eq(smart("请留意下一项中的设置是否会影响换行（正文\n  text = format(\"中文）\")", { cols = 42 }), "请留意下一项中的设置是否会影响换行（正文\n  text = format(\"中文）\")")
    eq(classify.code_score("rex 配置已经自动重载"), 0)
    eq(classify.code_score("rex do tests/run_tests.lua"), 4)
    eq(classify.code_score("rex config reload"), 4)
    eq(classify.code_score("其中提到了方案 (A)"), 0)
    eq(classify.code_score("以及短链接 (https://example.com)"), 0)
  end)

  test("regression Layers 2-3: counterexamples CE-1 through CE-18", function()
    eq(
      smart("为了避免显示异常请提前 set\nlayout.width=80，随后检查是否生效。", { cols = 44 }),
      "为了避免显示异常请提前 set layout.width=80，随后检查是否生效。"
    )
    eq(
      smart("为了避免频繁失败请将重试参数设定 for\nmax_retry=3，随后检查是否生效。", { cols = 48 }),
      "为了避免频繁失败请将重试参数设定 for max_retry=3，随后检查是否生效。"
    )
    eq(
      smart("Please review options (please set\nlayout.width=80) before reloading.", { cols = 48 }),
      "Please review options (please set layout.width=80) before reloading."
    )
    eq(
      smart("请检查文档说明并将视口列宽参数设置为\nwidth=80，并且附带短链接 (https://example.com)", { cols = 48 }),
      "请检查文档说明并将视口列宽参数设置为 width=80，并且附带短链接 (https://example.com)"
    )
    eq(
      smart("请检查文档说明并将自动换行模式设置为\nmode=auto，当 width == 0 时回退默认。", { cols = 48 }),
      "请检查文档说明并将自动换行模式设置为 mode=auto，当 width == 0 时回退默认。"
    )
    eq(
      smart("Check whether the layout setting works as expected (default\ntimeout=30, retries=3) before reloading.", { cols = 64 }),
      "Check whether the layout setting works as expected (default timeout=30, retries=3) before reloading."
    )
    eq(
      smart("说明（例如 1) 选项\n  width=80、2) 其他）生效。", { cols = 60 }),
      "说明（例如 1) 选项 width=80、2) 其他）生效。"
    )
    local t_sp = "以下是常见参数列表（正文\n  width=80       终端显示列宽"
    local t_tb = "以下是常见参数列表（正文\n  timeout=30\t超时时间秒数"
    eq(smart(t_sp, { cols = 80 }), t_sp)
    eq(smart(t_tb, { cols = 80 }), t_tb)
    local standalone_paren = "配置项说明如下。\n（默认主配置\n  width=80，用于标准终端）"
    eq(smart(standalone_paren, { cols = 120 }), standalone_paren)
    eq(
      smart("• 这一批任务（正文\nwidth auto、列表自动）全部通过。", { cols = 80 }),
      "• 这一批任务（正文 width auto、列表自动）全部通过。"
    )
    eq(
      smart("请检查以下参数（正文\n  width=80、\n  mode=auto）均已生效。", { cols = 80 }),
      "请检查以下参数（正文 width=80、mode=auto）均已生效。"
    )
    eq(
      smart("• 列表（正文\nwidth=80、\nmode=auto）完成。", { cols = 80 }),
      "• 列表（正文 width=80、mode=auto）完成。"
    )
    eq(smart("请参考说明「正文\n  width=80，用于测试」完成校验。", { cols = 80 }), "请参考说明「正文 width=80，用于测试」完成校验。")
    eq(smart("请参考说明『正文\n  mode=auto，用于测试』完成校验。", { cols = 80 }), "请参考说明『正文 mode=auto，用于测试』完成校验。")
    eq(smart("请参考手册《正文\n  timeout=30，用于测试》完成校验。", { cols = 80 }), "请参考手册《正文 timeout=30，用于测试》完成校验。")
    eq(
      smart("请看以下补充说明\nmode=fast，如果后续内容很长并且超过了终端\n的显示宽度就会自然换行。", { cols = 42 }),
      "请看以下补充说明\nmode=fast，如果后续内容很长并且超过了终端的显示宽度就会自然换行。"
    )
  end)

  test("sc-16: rejoin mid-command CLI wraps in prose/lists while keeping standalone commands", function()
    local exp = "在安装最新版本之前，建议运行 python -m pip install -U pip 更新当前使用的工具。"
    local cases = {
      { " 在安装最新版本之前，建议运行 python -m\n pip install -U pip 更新当前使用的工具。", exp },
      { "在安装最新版本之前，建议运行 python -m\n pip install -U pip 更新当前使用的工具。", exp },
      { "- 在安装最新版本之前，建议运行 python -m\n  pip install -U pip 更新当前使用的工具。", "- " .. exp },
      { "• 在安装最新版本之前，建议运行 python -m\npip install -U pip 更新当前使用的工具。", "• " .. exp },
      { " 在安装最新版本之前，建议运行 python -m pip install -U\n pip 更新当前使用的工具。", exp },
      { "在安装最新版本之前，建议运行 python -m pip install -U\n pip 更新当前使用的工具。", exp },
      { "- 在安装最新版本之前，建议运行 python -m pip install -U\n  pip 更新当前使用的工具。", "- " .. exp },
      { "• 在安装最新版本之前，建议运行 python -m pip install -U\npip 更新当前使用的工具。", "• " .. exp },
    }
    for i, tc in ipairs(cases) do
      for _, w in ipairs({ 42, 54, false }) do
        local opts = w and { cols = w } or nil
        eq(smart(tc[1], opts), tc[2], "sc-16 case=" .. i .. " w=" .. tostring(w))
      end
    end
    eq(smart(" 在安装最新版本之前，建议运行 python -m   \n pip install -U pip 更新当前使用的工具。  ", { cols = 42 }), exp)
    eq(smart(" 在安装最新版本之前，建议运行 python -m pip \n install -U pip 更新当前使用的工具。        ", { cols = 44 }), exp)
    eq(smart(" 在安装最新版本之前，建议运行 python -m pip     \n install -U pip 更新当前使用的工具。            ", { cols = 48 }), exp)
    eq(smart(" 在安装最新版本之前，建议运行 python -m pip install   \n -U pip 更新当前使用的工具。                          ", { cols = 54 }), exp)
    eq(smart(" 在安装最新版本之前，建议运行 python -m pip install -U pip 更新 \n 当前使用的工具。                                               ", { cols = 64 }), exp)

    eq(smart("在安装全局依赖之前，请先执行 npm install -g\npnpm 更新包管理器。", { cols = 42 }), "在安装全局依赖之前，请先执行 npm install -g pnpm 更新包管理器。")
    eq(smart("请先在终端里面运行 sudo\nchmod +x script.sh 给脚本添加执行权限。", { cols = 42 }), "请先在终端里面运行 sudo chmod +x script.sh 给脚本添加执行权限。")
    eq(smart("运行测试时可以使用 cargo test -p\ncore 执行核心单元测试。", { cols = 42 }), "运行测试时可以使用 cargo test -p core 执行核心单元测试。")
    eq(smart("在升级本地包管理器之前，请先执行 python -m\npip，然后重试。", { cols = 42 }), "在升级本地包管理器之前，请先执行 python -m pip，然后重试。")

    eq(smart("pip install -U pip", { cols = 42 }), "pip install -U pip")
    eq(smart("npm install -g pnpm", { cols = 42 }), "npm install -g pnpm")
    eq(smart("python -m\npip install -U pip", { cols = 42 }), "python -m\npip install -U pip")
    eq(smart("这里说明了如何安装工具：python -m\npip install -U pip", { cols = 42 }), "这里说明了如何安装工具：python -m\npip install -U pip")
    eq(smart("在升级本地包管理器之前，请先执行 python -m\npip install -U pip && echo done 更新工具。", { cols = 42 }), "在升级本地包管理器之前，请先执行 python -m\npip install -U pip && echo done 更新工具。")
    eq(smart("在升级本地包管理器之前，请先执行 python -m\npip install -U pip | grep ok 更新工具。", { cols = 42 }), "在升级本地包管理器之前，请先执行 python -m\npip install -U pip | grep ok 更新工具。")
    eq(smart("在升级本地包管理器之前，请先执行 python -m\npip install -U pip  更新工具。", { cols = 42 }), "在升级本地包管理器之前，请先执行 python -m\npip install -U pip  更新工具。")
    eq(smart("在升级本地包管理器之前，请先执行 python -m\n$ pip install -U pip 更新工具。", { cols = 42 }), "在升级本地包管理器之前，请先执行 python -m\n$ pip install -U pip 更新工具。")
    eq(smart("在升级本地包管理器之前，请先执行 python -m\nFOO=bar pip 更新工具。", { cols = 42 }), "在升级本地包管理器之前，请先执行 python -m\nFOO=bar pip 更新工具。")
    eq(smart("在调用内部辅助脚本时可以传入参数 mytool run\n--msg 中文）", { cols = 80 }), "在调用内部辅助脚本时可以传入参数 mytool run\n--msg 中文）")
  end)
end
