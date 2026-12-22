const {app, BrowserWindow, Menu} = require('electron');
app.whenReady().then(() => { const w = new BrowserWindow({x: 60, y: 60, width: 640, height: 440, useContentSize: true, title: 'TargetWeb'});
  w.webContents.on('context-menu', () => Menu.buildFromTemplate([{label: 'Alpha'}, {label: 'Beta'}]).popup({window: w})); w.loadURL(process.argv[process.argv.length - 1]); });
