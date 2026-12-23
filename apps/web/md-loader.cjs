// Turbopack loader: a markdown file becomes a module that exports its text.
module.exports = function markdownLoader(source) {
  return `export default ${JSON.stringify(source)};`;
};
