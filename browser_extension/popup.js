chrome.runtime.sendMessage({ op: 'status' }, (status) => {
  const box = document.getElementById('status');
  const text = document.getElementById('text');
  const hint = document.getElementById('hint');
  if (status && status.ok) {
    box.className = 'ok';
    const version = status.hello && status.hello.version ? ` ${status.hello.version}` : '';
    text.textContent = `BikeControl${version} is running`;
    hint.textContent = 'Open your trainer app (e.g. Grimpa) and choose BikeControl when it asks for a controller.';
  } else {
    box.className = 'off';
    text.textContent = 'BikeControl is not running';
    hint.textContent =
      'Open BikeControl on this computer and turn on "Connect using the browser extension" on the trainer app page.';
  }
});
