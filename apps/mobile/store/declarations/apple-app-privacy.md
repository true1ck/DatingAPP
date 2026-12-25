# Apple: App Privacy ("privacy labels")

App Store Connect, App Privacy. These answers follow from the code. **CONFIRM** marks what depends on
how you run the service: check it before you publish the answers.

- **Do you or your third-party partners collect data from this app?** Yes.
- **Do you use data to track users?** No. No advertising SDK, no advertising id, nothing shared with
  data brokers.
- Privacy policy URL: `https://<your domain>/privacy`

Enter exactly the types below. The app's `ios/Runner/PrivacyInfo.xcprivacy` says the same, and
`test/platform/store_material_test.dart` keeps the two in step.

| Category | Data type | Manifest key | Linked to the user | Purposes |
| --- | --- | --- | --- | --- |
| Contact Info | Name | `Name` | Yes | App Functionality |
| Contact Info | Email Address | `EmailAddress` | Yes | App Functionality |
| Contact Info | Phone Number | `PhoneNumber` | Yes | App Functionality |
| Location | Coarse Location | `CoarseLocation` | Yes | App Functionality, Product Personalization, Analytics |
| Sensitive Info | Sensitive Info | `SensitiveInfo` | Yes | App Functionality, Product Personalization |
| User Content | Photos or Videos | `PhotosorVideos` | Yes | App Functionality |
| User Content | Emails or Text Messages | `EmailsOrTextMessages` | Yes | App Functionality |
| User Content | Customer Support | `CustomerSupport` | Yes | App Functionality |
| User Content | Other User Content | `OtherUserContent` | Yes | App Functionality, Product Personalization |
| Identifiers | User ID | `UserID` | Yes | App Functionality, Analytics |
| Identifiers | Device ID | `DeviceID` | Yes | App Functionality |
| Purchases | Purchase History | `PurchaseHistory` | Yes | App Functionality |
| Usage Data | Product Interaction | `ProductInteraction` | Yes | Analytics |
| Diagnostics | Crash Data | `CrashData` | No | App Functionality |
| Diagnostics | Other Diagnostic Data | `OtherDiagnosticData` | No | App Functionality |
| Other Data | Other Data Types | `OtherDataTypes` | Yes | App Functionality, Product Personalization, Analytics |

## What is behind each

- **Name**: first name, and the name on the ID the member is checked with.
- **Email Address**: optional, only if the member adds one under You, for receipts and notices about
  their account.
- **Coarse Location**: the city and neighbourhood the member picks. The phone's location is never read.
- **Sensitive Info**: gender together with who they want to meet, religion (optional), the match
  between the selfie and the ID (by staff, or by Cashfree if you switch it on), and the comparison of
  selfies with banned accounts' faces (by staff, or by Amazon Rekognition if you switch it on). One
  face picture of a banned account is kept while the ban stands.
- **Other User Content**: prompts, written and chosen answers, preferences, the note sent with a yes,
  feedback after a date, reports.
- **Other Data**: date of birth, gender, height, job, company, education, languages, diet, smoking,
  drinking, children, what they are looking for.
- **Device ID**: the push notification token, with the platform and app version.
- **Purchase History**: the date pass, if you switch payments on. **CONFIRM**: card and UPI details are
  typed into Razorpay's own sheet and never reach Mila, so "Payment Info" is not declared. Read
  Razorpay's current guidance before switching payments on in the iPhone app.
- **Product Interaction**: only if a build has `POSTHOG_KEY` **and** the member agreed to analytics.
  The same gives Coarse Location and Other Data their Analytics purpose: joining the waiting list
  is counted with the city and gender.
  **CONFIRM**: without PostHog you may leave this row out and drop "Analytics" from User ID, then
  change the manifest to match.
- **Crash and diagnostic data**: only if a build has `SENTRY_DSN`. **CONFIRM** likewise.

## Not collected

Precise location, contacts, health, fitness, financial details, browsing or search history,
audio, video, advertising data. The server also keeps internet addresses in security logs; Apple has
no data type for that unless it is used to identify or locate someone, which it isn't.

If you start sending marketing messages (members can already opt in, but nothing sends any), add
"Developer's Advertising or Marketing" to Phone Number first.
