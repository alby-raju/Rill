<!-- Generated from Sources/Rill/Resources/Help.json by scripts/handbook.py -->

# Ask Rill

[← Handbook](../README.md) · [Conversation examples and privacy](../ASK-RILL.md)

[Help and actions](ask-rill.md#get-help-or-ask-for-an-action) · [Apple Intelligence](ask-rill.md#set-up-apple-intelligence) · [IBM Bob](ask-rill.md#connect-ibm-bob) · [Chat history](ask-rill.md#find-or-delete-a-saved-chat)

## Get help or ask for an action

Ask Rill can explain features, propose changes and prepare tests. The guide and simple workspace or collection creation requests work without a model.

1. Press ⇧⌘J. Ask “How do I create a workspace?” Choose **Read in Rill Help** to open the instructions.
2. To do it in chat, type “Create a workspace called Sandbox” or “Create a collection called Practice”. Leave out the name to be prompted.
3. Review the name. Choose **Create and switch** for a workspace or **Apply change** for a collection. **Edit message** lets you revise the proposal.
4. With a configured model, try “List my collections” or “Run the Practice collection”. Check each destination and request count before **Approve & Run**.

> [!NOTE]
> Work one action at a time. Enter credentials, choose files and configure identities in their native editors. Keep secrets out of chat.

<details>
<summary>Screenshot · Find the chat controls</summary>

[![Ask Rill opens over the current request with a message field and an Attach JSON button.](../images/agent-chat.png)](../images/agent-chat.png)

</details>

**Try in Ask Rill**　“Create a collection called Practice”

**Related**　[Create or switch a workspace](organize-work.md#create-or-switch-a-workspace) · [Set up Apple Intelligence](ask-rill.md#set-up-apple-intelligence) · [Connect IBM Bob](ask-rill.md#connect-ibm-bob)

## Set up Apple Intelligence

Apple Intelligence runs on a compatible Mac with macOS 26 or later. Guide answers remain available while the model is unavailable.

1. Turn on System Settings → Apple Intelligence & Siri. Allow the model to finish downloading.
2. Open Rill → Settings → **AI agents**, or choose **AI settings** in chat.
3. Select Apple Intelligence and check readiness. Choose Done, then retry your message.
4. Where supported, the footer shows the current model call’s token count. A new call can reset it within a reply.

> [!NOTE]
> Rill does not silently switch to IBM Bob. Approved API requests still go to their destinations.

**Try in Ask Rill**　“How do I set up IBM Bob?”

**Related**　[Get help or ask for an action](ask-rill.md#get-help-or-ask-for-an-action) · [Connect IBM Bob](ask-rill.md#connect-ibm-bob) · [Find or delete a saved chat](ask-rill.md#find-or-delete-a-saved-chat)

## Connect IBM Bob

IBM Bob is an optional external provider. IBM receives messages and limited context when you use it. Check your team’s policy first.

1. Install the approved Bob Shell with Node.js 24 or later. Complete setup and verify that bob runs in Terminal.
2. Open Rill → Settings → **AI agents** → IBM Bob. Use `command -v bob` in Terminal to find the executable. Select it with Choose…
3. In Settings, enter your inference API key. A general key also needs your Team ID.
4. Choose **Use IBM Bob** → Done. Switch back by selecting Apple Intelligence.

> [!NOTE]
> Clear removes the shell path. The × beside the key clears the typed key. Typed keys expire on quit. Blank fields can use BOB_API_KEY and BOB_TEAM_ID from the app’s environment.

<details>
<summary>Screenshot · Find the Bob Shell and key fields</summary>

[![AI agents settings with IBM Bob setup, executable picker and activation button.](../images/ai-bob.png)](../images/ai-bob.png)

</details>

**Try in Ask Rill**　“How do I use Apple Intelligence?”

**Related**　[Set up Apple Intelligence](ask-rill.md#set-up-apple-intelligence) · [Get help or ask for an action](ask-rill.md#get-help-or-ask-for-an-action) · [Find or delete a saved chat](ask-rill.md#find-or-delete-a-saved-chat)

## Find or delete a saved chat

Chat history starts enabled in each workspace. Rill encrypts up to 50 conversations and 200 replies in total on this Mac with a key in Keychain.

1. Choose the clock inside Ask Rill. Search saved conversations and open one to read it without sending it again.
2. Turn off Save chats to pause recording. Use the trash button to remove one chat or Clear history to remove them all.
3. Choose New chat for a fresh conversation without attachments. Closing the panel only hides the current chat.

> [!NOTE]
> Pausing preserves earlier chats. An external provider can keep its own history. API responses have a separate history.

**Try in Ask Rill**　“How do I compare responses?”

**Related**　[Get help or ask for an action](ask-rill.md#get-help-or-ask-for-an-action) · [Compare earlier responses](send-and-inspect.md#compare-earlier-responses) · [Connect IBM Bob](ask-rill.md#connect-ibm-bob)

---

[Back to chapter links](#ask-rill) · [All topics](../README.md)
