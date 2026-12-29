browser.runtime.onInstalled.addListener(async () => {
  const reply = await browser.runtime.sendNativeMessage("application.id", {
    name: "version",
  });
  console.log("SafariCore version", reply.coreVersion);
});
