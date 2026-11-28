<div align="center">
  <h1>▶︎ RCProxy Desktop</h1>
  <h3>The macOS companion of <a href="https://github.com/RCaroff/RCProxy">RCProxy</a>: watch the HTTP requests of your iOS and tvOS apps, live.</h3>
</div>

+ No proxy, no certificate, no Wi-Fi setup: the app sends its requests to the Mac by itself. Ideal for Apple TV.
+ Requests show up in real time, while they are still in flight.
+ Sortable table, search, success / errors filter.
+ The detail beside the requests, or below them (⌥⌘L).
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

That is what the rules of the **Mocks** window (⇧⌘M) work on. A rule picks requests by **base URL** and **path**, optionally by method, and then:
+ **mocks the response**: status, headers, body and delay. The app receives it and nothing is sent to the server;
+ and/or **modifies the request** before it is sent: another host (`staging.example.com`, `http://localhost:8080`) or a whole other URL, headers to set or remove, another body.

+ **Base URL**: a host, with an optional scheme and port: `api.example.com`, `https://localhost:8080`. `*` stands for any characters: `*.example.com` covers every environment (`api.example.com`, `api-qa.example.com`…), `*` alone any host. Without a scheme, `http` and `https` both match.
+ **Path**: `/v1/home`, matched as a whole. `*` stands for any characters but `/`, `**` for anything (`/api/**`). Empty: every path.
+ The query is ignored. The editor shows the URL being mocked, and how many logged requests it matches; the buttons next to both fields pick a host (or its every-environment form) and a path among the logged requests.

The first enabled rule that matches wins; drag the rules to reorder them. **Create Mock…** (⌥⌘M) on a request starts a rule from its response. Mocked and modified requests are marked in the list, and the detail says which rule applied. The **Activate mocks** switch, at the top of the window, turns every rule off at once.

#### Bodies and headers are JSON files
The body and the headers of a mock are files, in a folder that follows the URL of the rule:

```
~/.rcproxydesktop/
├── mocks.json                          the rules
└── mocks/
    ├── api.example.com/v1/home/
    │   ├── response-body.json          the body of the mocked response
    │   └── response-headers.json       its headers
    └── *.example.com/v1/home/
        └── request-body.json           the body sent instead of the one of the app
```

+ **Body**: bring an existing file with **Import File…** (it is copied there, the original is left untouched), or type it and save it with **Save** (⌘S); the first save creates the file. Closing the window (or quitting) with unsaved changes asks whether to save them, discard them, or go back to editing. The handle under the editor makes it taller, and the ⤢ button opens it in a window of its own, to size at will. The editor is the same as for the bodies of the requests: **Text** with colors and line numbers, **Tree** to check what the JSON parses to, and the place where it stops being valid.
+ **Headers**: a JSON object, a header per member (`{ "Content-Type": "application/json" }`). They are edited in the window as a list, saved as you type. **Import File…** and the magnifier (show in Finder) work for them too.
+ When the base URL or the path changes, the files move with it. Two rules of the same URL get `response-body.json` and `response-body-2.json`.
+ The files are read for each request: edit them in any other app, and the next request gets the new content. When a rule points at a file that is not there (or not valid), the rule shows a warning, and buttons let you import the file again or create it.

#### The configuration file
The rules live in a JSON file, `mocks.json`, saved at every change. By default it is `~/.rcproxydesktop/mocks.json`; **Configuration ▸ Show in Finder** takes you there. You can edit it by hand: RCProxy Desktop reads it again as soon as it changes (and tells you where the JSON is wrong if it is).

The configuration holds the rules only: the bodies and the headers of the responses are not written in it, the rules point at their files.

```json
{
  "version": 1,
  "rules": [
    {
      "name": "Home, empty",
      "enabled": true,
      "baseURL": "*.example.com",
      "path": "/v1/home",
      "method": "GET",
      "response": {
        "status": 200,
        "delay": 0,
        "headers": "mocks/*.example.com/v1/home/response-headers.json",
        "body": "mocks/*.example.com/v1/home/response-body.json"
      }
    },
    {
      "name": "Staging",
      "baseURL": "api.example.com",
      "request": {
        "host": "staging.example.com",
        "headers": { "X-Env": "staging", "Authorization": "" },
        "replaceBody": true,
        "body": "mocks/api.example.com/request-body.json"
      }
    }
  ]
}
```

+ Without `path`, every path matches; without `method`, any method.
+ A `response` section mocks the response, a `request` section modifies the request; `"enabled": false` in a section keeps it without applying it.
+ `body` and the `headers` of a `response` are paths of JSON files: relative to the configuration file, absolute, or starting with `~`.
+ The `headers` of a `response` may also be written as an object right in the configuration (by hand, or by an older version of RCProxy Desktop): they are moved to their own file as soon as the configuration is read, once the rule has a base URL.
+ The `headers` of a `request` stay in the configuration, as an object: an empty value removes the header from the request.
+ Rules written with `match` and `pattern` (RCProxy Desktop before the base URL) are converted, and their bodies move to the `mocks` folder.
+ Everything but `rules` is optional, and unknown keys are ignored.

To share mocks with your team, from the **Configuration** menu:
+ **Export…** writes the configuration and a copy of every body and headers file to a folder, ready to be sent or committed;
+ **Open Configuration…** works on another configuration file from then on, for instance the one of a shared repository: its rules replace the ones displayed, and your changes are saved to it;
+ **Import Rules…** adds the rules of another configuration file to the current ones, and copies their files to the folders of their URLs;
+ **New Configuration…** starts an empty configuration file, in `~/.rcproxydesktop` unless you pick another folder, to keep several sets of mocks.

Everything is kept in `~/.rcproxydesktop` by default: the configuration files at its root, the bodies and headers (created or imported) in `mocks`. A configuration opened from another folder keeps its files in the `mocks` folder next to it.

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
| ⌘S | Save the response body of the selected request; in the Mocks window or a body window, save the body being edited |
| ⌘R | Edit the selected request and send it again |
| ⌥⌘M | Create a mock from the selected request |
| ⇧⌘M | Open the Mocks window |
| ⇧⌘D | Connect or disconnect the selected device |
| ⌥⌘L | Show the detail beside the requests, or below them (also in the toolbar) |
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
