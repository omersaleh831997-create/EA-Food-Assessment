export default [{
  files: ['**/*.js'],
  languageOptions: { ecmaVersion: 2022, sourceType: 'module', globals: {
    console: 'readonly', process: 'readonly', setTimeout: 'readonly',
  } },
  rules: { 'no-unused-vars': 'error', 'no-undef': 'error', 'eqeqeq': 'error' },
}];
