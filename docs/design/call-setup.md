# Set up incoming calls for a family member

**In development.** Keep forwarding off until a call to the second number works on a locked iPhone. If anything stops working, turn forwarding off first using step 4. Keep another way to reach each other. Don’t rely on this for emergencies.

The aim is simple. People call the usual number. The iPhone rings, the person answers as usual and large captions appear. The family’s home computer needs power and internet all the time. If it goes offline, callers may get voicemail or a busy tone.

The caller’s number passes through Apple’s push service so the iPhone can show who is calling.

## 1. Get a second Israeli number

1. Ask an internet phone provider for a local Israeli number that can receive forwarded calls. Ask for **SIP login details** so the family computer can take the call. Check the monthly cost, cancellation terms and whether the original caller’s number comes through.
2. On the provider’s own site, choose a new number, select Israel and choose the local number. Keep the usual mobile number with its current company. Button names vary by provider.
3. A family member creates the account, completes the provider’s ID check and approves the payment. Ask for incoming calls only.
4. Open the new line in the account and look for **SIP settings**. Keep the server address, login and password on the family computer only. The person setting up Ozen there will need them.

**Check** that the provider shows the new number as active and the computer shows the line as signed in. Call the new number directly again after step 3.

**Undo** by turning off forwarding first. Sign the computer out of the line, then open the provider’s account, choose the second number and request cancellation. Get confirmation that billing stopped.

## 2. Have the person who manages Ozen’s Apple account prepare calls

Do this once for the build. A family member installing Ozen doesn’t need a developer membership. Only the account holder or an administrator should do these steps. Download the push key on the family computer itself.

1. Sign in to [Apple Developer](https://developer.apple.com/account/). Choose the Ozen team. In **Membership details**, note the **Team ID**.
2. Open **Certificates, Identifiers & Profiles → Identifiers**. Select Ozen’s iPhone App ID, click **Edit**, copy the **Bundle ID**, tick **Push Notifications**, then **Save** and **Confirm** if asked. [Apple’s capability guide](https://developer.apple.com/help/account/identifiers/enable-app-capabilities/)
3. Choose **Keys → +**, name the new key for Ozen calls, tick **Apple Push Notification service** and click **Configure**. Choose **Production** for TestFlight and **Topic Specific** for Ozen. Confirm the selection, continue and check the details before clicking **Confirm**. Note the **Key ID**. Choose **Download**, then **Done**. Apple lets you download the file only once. Never send it in a message or put it in a shared folder. [Apple’s key guide](https://developer.apple.com/help/account/keys/create-a-private-key/)
4. In **Profiles**, choose Ozen’s App Store distribution profile. Click **Edit**, check the app and distribution certificate, then **Generate** and **Download**. Give the refreshed profile to the person preparing the build. If Xcode manages signing, have that person refresh signing in Xcode. [Apple’s profile guide](https://developer.apple.com/help/account/provisioning-profiles/edit-download-or-delete-profiles/)
5. Have the person setting up the home computer save the key and settings using the private folder instructions below. Restart Ozen on the computer.

**Check** that Push Notifications is selected when you reopen the App ID and the new profile is valid. A connection check tells you Apple is reachable. Only the call in step 3 checks the key and phone together.

**Undo** by turning off forwarding, stopping the computer’s call service and removing its private settings. For a dedicated unused key, choose **Keys → the Ozen calls key → Revoke** and confirm. Revocation is permanent. Before disabling Push Notifications or changing a profile, have the build owner check whether other builds need it. If safe, untick the capability, save and regenerate the profile.

## 3. Install the approved test build

1. Wait for the build owner’s go-ahead and invitation. Back up anything important in Ozen before replacing the installed version.
2. On the iPhone, open the **App Store**, search for **TestFlight** from Apple and tap **Get**. Open the invitation on this iPhone, tap **View in TestFlight**, then **Accept** and **Install**. For an existing tester, choose **Update**. [Apple’s TestFlight instructions](https://testflight.apple.com/)
3. Open Ozen, pair it with the family computer using its pairing page and enable calls. Allow microphone access for conversations. If the build has no call option, stop here.
4. Leave Ozen for the Home Screen, lock the phone and use another phone to call the **second** number. Try again away from home Wi-Fi.

**Check** that the normal incoming call screen appears. Answer once, say a sentence, check the captions and make sure both people hear each other. Hang up and try again with the caller hanging up before anyone answers. The ringing should stop. TestFlight builds expire after 90 days at most. Check the expiry in TestFlight and update in time.

**Undo** by switching forwarding off first, switching calls off in Ozen, then opening **TestFlight → Ozen → Stop Testing**. Install the regular Ozen version from the App Store again.

## 4. Forward every call on the iPhone

1. Ask the mobile company whether forwarding uses plan minutes, costs extra or changes voicemail. Keep a note of any existing forwarding setting. Stay in cellular coverage.
2. Open **Settings → Apps → Phone → Call Forwarding**. On a phone with two lines, select the usual mobile line. If the option is missing, ask the mobile company to set up forwarding for all calls.
3. Turn **Call Forwarding** on. Tap **Forward To**, enter the second Israeli number, then tap **Back**. Reopen the setting and check every digit. [Apple’s forwarding instructions](https://support.apple.com/guide/iphone/set-up-call-forwarding-iph7405291c4/ios)

**Check** by locking the iPhone and calling the **usual** number from another phone. Check the caller’s name or number, answer normally and repeat the caption and sound test. If it fails, undo forwarding straight away.

**Undo** in **Settings → Apps → Phone → Call Forwarding**. Select the same line and turn it off or restore the previous setting. If the company set it up, ask them to restore normal calls and voicemail. Call the usual number again to check it rings directly.

## Private folder for the home computer helper

On a Linux or Mac home computer, use the account that runs Ozen. Create `~/.ozen-calls` with permissions `700`. Save the downloaded file there as `push.p8` and create `push.json` alongside it. Set both files to `600`. Replace the three descriptions below with the values copied from Apple.

```json
{
  "key_file": "push.p8",
  "key_id": "Key ID",
  "team_id": "Team ID",
  "bundle_id": "Ozen iPhone Bundle ID"
}
```

The call hub keeps the only list of paired phones in `call-devices.json` in the home server’s data folder. Ozen manages this file. Keep both folders private, outside the source code and cloud storage. A development build needs a key that allows the sandbox environment.
