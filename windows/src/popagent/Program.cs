using PopAllInOne;

// `script` is for the app itself: it runs a JavaScript plugin here, so that a broken one cannot take the app down.
if (args is ["script"]) return await PluginScript.Serve(Console.OpenStandardInput(), Console.OpenStandardOutput());
return 0;
