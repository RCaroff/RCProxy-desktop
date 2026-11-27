<div align="center">
  <h1>▶︎ RCProxy Desktop</h1>
  <h3>The macOS companion of <a href="https://github.com/RCaroff/RCProxy">RCProxy</a>: watch the HTTP requests of your iOS and tvOS apps, live.</h3>
</div>

+ No proxy, no certificate, no Wi-Fi setup: the app sends its requests to the Mac by itself. Ideal for Apple TV.
+ Requests show up in real time, while they are still in flight.
+ Sortable table, search, success / errors filter.
+ Query parameters, headers and bodies of each request.
+ Collapsible JSON tree with search, or raw text.
+ Copy as cURL, copy or save any body, copy any value.
+ Several devices at once, automatic reconnection.

## ▼ Requirements
+ macOS 14 or later
+ Xcode 16 or later
+ An app embedding [RCProxy](https://github.com/RCaroff/RCProxy) 4.0 or later (4.1 for mocks)

## ▼ Build
Open `RCProxyDesktop.xcodeproj` and run the `RCProxyDesktop` scheme.

The project uses the RCProxy package through a local reference (`../RCProxy`): keep both folders side by side, or replace the reference with `https://github.com/RCaroff/RCProxy.git` in the *Package Dependencies* of the project.

## ▼ How to use it
1. In your app, declare the Bonjour services of RCProxy in the `Info.plist` (once):
```
<key>NSBonjourServices</key>
<array>
    <string>_rcproxy._tcp</string>
    <string>_rcproxy._udp</string>
</array>
<key>NSLocalNetworkUsageDescription</key>
<string>Sends the network requests of the app to RCProxy Desktop.</string>
```
2. Launch RCProxy Desktop. The first time, macOS asks whether it may find devices on your local network: allow it.
3. Run your app, on a device or a simulator, open RCProxy and turn on the `RCProxy Desktop` toggle above the requests. The app shows up in the sidebar of RCProxy Desktop: click on `Connect`.
4. The app asks for a confirmation and shows the same code as RCProxy Desktop. With `Always Allow`, the Mac reconnects on its own the next times.

The toggle is remembered by the app: the next launches are streamed from their very first request.
The Mac and the device must be on the same network (or close enough for a peer-to-peer link).

### Edit and resend
Select a request and choose **Edit and Resend…** (⌘R, toolbar or contextual menu): change the method, the URL, the headers or the body, then send. The request leaves from the Mac and is listed with the others, marked ↻. The app does not see it, and mocks do not apply to it: it is meant to test the backend.

### Mocks
With an app embedding RCProxy 4.1, a connected RCProxy Desktop *runs* the requests of the app: the app hands each request over to the Mac, which performs it and sends the response back. The status bar says “Requests run on this Mac”.

That is what the rules of the **Mocks** window (⇧⌘M) work on. A rule picks requests by domain or by URL (starts with, contains, is), optionally by method, and then:
+ **mocks the response**: status, headers, body and delay. The app receives it and nothing is sent to the server;
+ and/or **modifies the request** before it is sent: another host (`staging.example.com`, `http://localhost:8080`) or a whole other URL, headers to set or remove, another body.

The first enabled rule that matches wins; drag the rules to reorder them. **Create Mock…** (⌥⌘M) on a request starts a rule from its response. Mocked and modified requests are marked in the list, and the detail says which rule applied. The **Activate mocks** switch, at the top of the window, turns every rule off at once.

#### Bodies are JSON files
The body of a mock is always a file of `~/.rcproxydesktop/bodies`. Either you bring an existing one with **Import File…** (it is copied there, the original is left untouched), or you just type: a file is created there, and saved as you go. The editor is the same as for the bodies of the requests: **Text** with colors and line numbers, **Tree** to check what the JSON parses to, and the place where it stops being valid.

The file is read for each request: edit it in any other app, and the next request gets the new content. When a rule points at a file that is not there, the rule shows a warning, its body says so, and buttons let you import the file again or create it.

#### The configuration file
The rules live in a JSON file, `mocks.json`, saved at every change. By default it is `~/.rcproxydesktop/mocks.json`; **Configuration ▸ Show in Finder** takes you there. You can edit it by hand: RCProxy Desktop reads it again as soon as it changes (and tells you where the JSON is wrong if it is).

```json
{
  "version": 1,
  "rules": [
    {
      "name": "Home, empty",
      "enabled": true,
      "match": "urlPrefix",
      "pattern": "https://api.example.com/v3/home",
      "method": "GET",
      "response": {
        "status": 200,
        "delay": 0,
        "headers": { "Content-Type": "application/json" },
        "body": "bodies/home-empty.json"
      }
    },
    {
      "name": "Staging",
      "match": "domain",
      "pattern": "api.example.com",
      "request": {
        "host": "staging.example.com",
        "headers": { "X-Env": "staging", "Authorization": "" },
        "replaceBody": true,
        "body": "bodies/staging-request.json"
      }
    }
  ]
}
```

+ `match` is `domain`, `urlPrefix`, `urlContains` or `urlExact`; without `method`, any method matches.
+ A `response` section mocks the response, a `request` section modifies the request; `"enabled": false` in a section keeps it without applying it. In the request headers, an empty value removes the header.
+ `body` is the path of a JSON file: relative to the configuration file, absolute, or starting with `~`.
+ Everything but `rules` is optional, and unknown keys are ignored.

To share mocks with your team, from the **Configuration** menu:
+ **Export…** writes the configuration and a copy of every body to a folder, ready to be sent or committed;
+ **Open Configuration…** works on another configuration file from then on, for instance the one of a shared repository: its rules replace the ones displayed, and your changes are saved to it;
+ **Import Rules…** adds the rules of another configuration file to the current ones, and copies their bodies to `~/.rcproxydesktop/bodies`;
+ **New Configuration…** starts an empty configuration file, in `~/.rcproxydesktop` unless you pick another folder, to keep several sets of mocks.

Everything is kept in `~/.rcproxydesktop` by default: the configuration files at its root, the bodies (created or imported) in `bodies`. A configuration opened from another folder keeps its bodies in the `bodies` folder next to it.

Good to know:
+ the requests leave from the Mac: its network applies (VPN, proxy, IP address), not the one of the device;
+ if the Mac disconnects or quits, the app takes its requests back, pending ones included;
+ apps embedding RCProxy 4.0 are only watched: the status bar says so.

### Shortcuts
| | |
|---|---|
| ⌘K | Clear the requests |
| ⌘1 / ⌘2 / ⌘3 | Show all / success only / errors only |
| ⇧⌘C | Copy the selected request as cURL |
| ⇧⌘U | Copy the URL of the selected request |
| ⌘S | Save the response body |
| ⌘R | Edit the selected request and send it again |
| ⌥⌘M | Create a mock from the selected request |
| ⇧⌘M | Open the Mocks window |
| ⇧⌘D | Connect or disconnect the selected device |
| ← / → | Collapse / expand the selected JSON node |
| ⌥-click on a chevron | Expand or collapse a whole subtree |
| ⌘F | Find in the raw text of a body |

### Nothing shows up?
+ Check that RCProxy Desktop is allowed in *System Settings › Privacy & Security › Local Network*.
+ Check that the `RCProxy Desktop` toggle of your app is on. Under it, RCProxy tells whether the app is visible, and what is missing otherwise (for instance the `NSBonjourServices` of the `Info.plist`).

## ▼ Demo mode
Launch the app with the `-demo YES` argument to fill it with sample requests, without any device:

```
open "RCProxy Desktop.app" --args -demo YES
```

## ▼ How it works
While its switch is on, the app embedding RCProxy advertises itself with MultipeerConnectivity; RCProxy Desktop browses, and invites the devices you connect to. Each device gets its own encrypted session.
The model and the protocol live in the `RCProxyCore` product of the RCProxy package, shared by both sides.
