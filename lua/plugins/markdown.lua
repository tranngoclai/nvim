return {
  {
    "MeanderingProgrammer/render-markdown.nvim",
    -- Pinned: lua/tirenvi-tweaks patches its internals. Bump after checking the tweaks still work.
    commit = "54380ca2a56c2b4d87e6225bcbd4acc9e2411392",
    ft = "markdown",
    opts = {
      render_modes = true,
      anti_conceal = { enabled = false },
      win_options = { concealcursor = { rendered = "nvic" } },
      checkbox = { enabled = true },
    },
  },
  {
    -- Edit tables as real buffer lines (:Tir toggle). Needs `tir-gfm-lite` on PATH:
    -- uv tool install "tir-gfm-lite==0.1.6"
    "kibi2/tirenvi.nvim",
    -- Pinned for the same reason as render-markdown above.
    commit = "18788822e272a973786c923c6c46d2b808f36ae4",
    lazy = false,
    config = function()
      -- Level 2 matches how tirenvi-tweaks measures cells (visible width after conceal).
      require("tirenvi").setup({ ui = { conceal = { level = 2 }, manage_wrap = false } })
      -- Conceal-aware cell widths, word wrap in cells, live realign with cursor kept, refit on resize,
      -- link URLs shortened in grid view, render-markdown/spell off there: lua/tirenvi-tweaks/init.lua
      require("tirenvi-tweaks").setup()
    end,
  },
}
