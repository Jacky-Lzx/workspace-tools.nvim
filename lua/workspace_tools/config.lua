local validators = require('base_tools.config.validators')
local context = require('workspace_tools.context')
local strings = validators.list_of(validators.type('string'))
local callbacks = { default = {}, replace = true, validate = validators.list_of(validators.type('function')) }

return require('base_tools.config').new({
  directory = { default = vim.fn.stdpath('state') .. '/workspace-tools', validate = validators.nonempty_string() },
  auto_save = { default = true, validate = validators.type('boolean') },
  auto_restore = { default = false, validate = validators.type('boolean') },
  suppressed_dirs = { default = { '~/', '~/Projects', '~/Downloads', '/' }, replace = true, validate = strings },
  close_filetypes_on_save = {
    default = { 'checkhealth', 'tasktools', 'tasktoolsoutput' },
    replace = true,
    validate = strings,
  },
  sessionoptions = {
    default = 'buffers,curdir,folds,tabpages,winsize,winpos,localoptions',
    validate = validators.type('string'),
  },
  picker = {
    default = 'auto',
    validate = validators.any_of(validators.one_of({ 'auto', 'builtin', 'selection' }), validators.type('function')),
  },
  hooks = {
    fields = {
      pre_save = callbacks,
      post_save = callbacks,
      pre_restore = callbacks,
      post_restore = callbacks,
      post_delete = callbacks,
    },
  },
}, { context = context })
