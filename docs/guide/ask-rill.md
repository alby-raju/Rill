<!-- Generated from Sources/Rill/Resources/Help.json by scripts/handbook.py -->

# Ask Rill

[← Handbook](../README.md) · [Conversation examples and privacy](../ASK-RILL.md)

[Help and actions](ask-rill.md#get-help-or-ask-for-an-action) · [Apple Intelligence](ask-rill.md#set-up-apple-intelligence) · [IBM Bob](ask-rill.md#connect-ibm-bob) · [Chat history](ask-rill.md#find-or-delete-a-saved-chat)

## Get help or ask for an action

Press ⇧⌘J to open Ask Rill. Choose Local tools to inspect a request without a model. To try the English chat preview, open AI settings below the message box.

1. Select Apple, IBM Bob, Google Gemini or OpenAI. For Gemini or OpenAI, enter your API key in Settings. Choose Enable for your provider. Chat stays on across windows until you quit, change provider settings or turn it off.
2. Open a request and ask a question. For an external provider, review the message, then choose Keep local, Share once or Share for this chat. Choose Stop sharing to restore prompts. Sharing up to four recent turns is optional and separate from saving history.
3. For a saved collection, open its tab and choose **Test collection with Ask Rill**. For a file, choose Attach JSON and Review file. Choose an operation if asked, then enter the server in the local address field.
4. Check the method, destination, credentials and count before **Approve & Run**. Cancel keeps the request unsent.

> [!NOTE]
> Questions cannot approve changes or runs. Use Last turn diagnostics in AI settings to inspect timing and errors. Help → Rill Offline Help is always available.

<details>
<summary>Screenshot · Find the chat controls</summary>

[![Ask Rill opens over the current request with a message field and an Attach JSON button.](../images/agent-chat.png)](../images/agent-chat.png)

</details>

**Example for the chat preview**　“Create a collection called Practice”

**Related**　[Create or switch a workspace](organize-work.md#create-or-switch-a-workspace) · [Set up Apple Intelligence](ask-rill.md#set-up-apple-intelligence) · [Connect IBM Bob](ask-rill.md#connect-ibm-bob)

## Set up Apple Intelligence

On a compatible Mac with macOS 26 or later, Apple Intelligence can answer questions and propose actions on the device.

1. Turn on System Settings → Apple Intelligence & Siri. Allow the model to finish downloading.
2. Open Rill → Settings → **AI agents** → Apple. Check availability and choose Enable Apple Intelligence. Try a question in Ask Rill (⇧⌘J).
3. To create a draft, open File → Draft from Description… Choose Apple Intelligence there and enter a short description without secrets.
4. Choose Generate and inspect the result. Sending an API request requires a separate action.

> [!NOTE]
> The chat preview turns off when you quit. Rill never switches providers automatically. Approved API requests still go to their destinations.

**Example for the chat preview**　“How do I set up IBM Bob?”

**Related**　[Get help or ask for an action](ask-rill.md#get-help-or-ask-for-an-action) · [Connect IBM Bob](ask-rill.md#connect-ibm-bob) · [Find or delete a saved chat](ask-rill.md#find-or-delete-a-saved-chat)

## Connect IBM Bob

IBM Bob is an optional external provider in the chat preview. A saved selection alone grants no permission to send messages.

1. Check your team’s policy before using an external provider. Inspect the settings under Rill → Settings → **AI agents** → IBM Bob.
2. For an approved Bob Shell installation, use `command -v bob` in Terminal to locate the executable. Select it with Choose…
3. An inference key belongs in the API key field. A general key also needs the Team ID. Choose Enable IBM Bob for this session.
4. Review the sharing prompt. Choose Keep local to decline, Share once for one turn or Share for this chat. Stop sharing restores prompts.

> [!NOTE]
> Clear removes the shell path. The × beside the key clears the typed key. Typed keys expire on quit. Blank fields can use BOB_API_KEY and BOB_TEAM_ID from the app’s environment.

<details>
<summary>Screenshot · Find the Bob Shell and key fields</summary>

[![AI agents settings with IBM Bob setup, executable picker and activation button.](../images/ai-bob.png)](../images/ai-bob.png)

</details>

**Example for the chat preview**　“How do I use Apple Intelligence?”

**Related**　[Set up Apple Intelligence](ask-rill.md#set-up-apple-intelligence) · [Get help or ask for an action](ask-rill.md#get-help-or-ask-for-an-action) · [Find or delete a saved chat](ask-rill.md#find-or-delete-a-saved-chat) · [Set up MCP in IBM Bob Shell](mcp.md#set-up-mcp-in-ibm-bob-shell)

## Find or delete a saved chat

Chat history starts enabled in each workspace. Rill encrypts up to 50 conversations and 200 replies in total on this Mac with a key in Keychain.

1. Choose the clock inside Ask Rill. Search saved conversations and open one to read it without sending it again.
2. Turn off Save chats to pause recording. Use the trash button to remove one chat or Clear history to remove them all.
3. Reopening Ask Rill takes you to chat Home. Choose Resume chat or Resume review to continue. New chat clears the current draft, attachments and pending review. Saved conversations stay in history.

> [!NOTE]
> Pausing keeps earlier chats and the live task. Reading an archive never restores a pending approval. Response History is separate.

**Example for the chat preview**　“How do I compare responses?”

**Related**　[Get help or ask for an action](ask-rill.md#get-help-or-ask-for-an-action) · [Compare earlier responses](send-and-inspect.md#compare-earlier-responses) · [Connect IBM Bob](ask-rill.md#connect-ibm-bob)

---

[Back to chapter links](#ask-rill) · [All topics](../README.md)
