-- Tests for Neovim init/core API
-- Tests basic configuration loading and core Neovim functionality

describe("init", function()
	describe("settings", function()
		it("should load without errors", function()
			assert.has_no.errors(function()
				package.loaded["config.settings"] = nil
				require("config.settings")
			end)
		end)
	end)
end)
