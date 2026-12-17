// Entry point when the hosting panel uses the repository root as the app root.
// Installs dependencies if a Git pull left node_modules empty, then boots the API.
require('./server/bootstrap').ensureDeps(__dirname);
require('./server/index.js');
