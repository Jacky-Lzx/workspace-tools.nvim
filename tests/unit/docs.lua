local test = require('base_tools.test')
test.it('checks Markdown links, Lua examples, help tags and native setup', require('base_tools.test.docs').check)
test.run()
