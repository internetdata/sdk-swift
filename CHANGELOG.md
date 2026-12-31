# Changelog

What each release changed for you, newest first. Each line is a commit's summary, linked to its full description and diff. Releases before 2.3.1 are described by their release commits.

## 4.6.2 - 2026-12-31

### Fixes

- Take the published spec of 2026-12-29: new words for a low ISP proxy confidence ([`2dd2ee4`](https://github.com/internetdata/sdk-swift/commit/2dd2ee4c6fc00626c7a6698dd50d2e14ade0cc84))
- Refuse every bare @ past a base URL's host ([`0ca1544`](https://github.com/internetdata/sdk-swift/commit/0ca154432197f407fee684b6ba7b784f5c0edcdd))
- Refuse an IPv4 address written with leading zeros, such as 010.8.8.8 ([`cfe6367`](https://github.com/internetdata/sdk-swift/commit/cfe63675875676f150714bf8029d6b755b6c3b20))
- A host of brackets alone is an error, not a crash ([`fa334b0`](https://github.com/internetdata/sdk-swift/commit/fa334b03d8e314be0e4eaa71f636b5f3b9d77b08))
- Send more than eight requests at a time over HTTP/1.1 ([`715b925`](https://github.com/internetdata/sdk-swift/commit/715b925d0a0fbf0a62efdef1b8100ac5499570d9))
- Fail at once, with the cause, when the API can't be reached ([`40d5c13`](https://github.com/internetdata/sdk-swift/commit/40d5c13830c99de27e326a749efafca5da803f7b))
- A batch waiting on a canceled one asks again in one batch ([`986317d`](https://github.com/internetdata/sdk-swift/commit/986317dbf1d135cc3197f2227762a00628469915))
- Open at most 64 HTTP/1.1 connections a host ([`0b7fb83`](https://github.com/internetdata/sdk-swift/commit/0b7fb83e343af246447a8b09e93e7b3d8471cf16))
- An OAuth token call still retries a connection that fails ([`faba986`](https://github.com/internetdata/sdk-swift/commit/faba9866ef33bdfd4a9c6d9b0ba4f197e35b851b))
- Try a failed token call's connection again on Apple platforms too ([`5cdcc4e`](https://github.com/internetdata/sdk-swift/commit/5cdcc4e2b3e8a7b1a2be4ee64578cf79dc6f8ed0))
- Take the published spec of 2026-12-30: isDnsResolver may be a name server ([`20fdf96`](https://github.com/internetdata/sdk-swift/commit/20fdf966a92d3ac27c56e07608bcd53315872f8a))

## 4.6.1 - 2026-12-29

### Fixes

- Refuse a base URL whose password holds a raw /, ? or # ([`88b2989`](https://github.com/internetdata/sdk-swift/commit/88b29892649b53d18c93e76964a7c2459addf5c8))
- Printing a client shows no password that lands past the base URL's host ([`b29408f`](https://github.com/internetdata/sdk-swift/commit/b29408fb307e25198fccc473a7b9c4fd5e547e83))
- Report the status an answer came under when a call refuses it ([`5ca4ee8`](https://github.com/internetdata/sdk-swift/commit/5ca4ee846ad0ebfd9f9c7eba2cee386b9172638c))

## 4.6.0 - 2026-12-28

### Features

- Spec 2026.12.27.2: residential and mobile proxy details say how the address matched ([`dafe696`](https://github.com/internetdata/sdk-swift/commit/dafe6963aa8754202c579037b45768cb0c68843c))

### Fixes

- Keep over-long batch lines from failing the addresses sent with them ([`60d9224`](https://github.com/internetdata/sdk-swift/commit/60d9224955c12883cfe66bc56c795956c3fe2ede))
- A port past 65535 in the base URL is a bad request, not a crash ([`21b430f`](https://github.com/internetdata/sdk-swift/commit/21b430f61885171a6f53657cf3017a89df143b90))
- Download: a redirect to anything but a whole http or https link is a server error ([`ed3000c`](https://github.com/internetdata/sdk-swift/commit/ed3000c8280ae27aef5d398bb165d6370d3d27f1))

## 4.5.1 - 2026-12-27

### Fixes

- Refuse a null in an AS or a domain answer, as in a lookup's ([`e2a298c`](https://github.com/internetdata/sdk-swift/commit/e2a298c496e9dbb0fe306ce49d7ebc3e65bc8fa3))
- Printing or dumping a token or a device sign-in shows no secret ([`1bbadbb`](https://github.com/internetdata/sdk-swift/commit/1bbadbb78d30f2c7c7be1e3e7b454dd69cb6be52))

## 4.5.0 - 2026-12-26

### Features

- Spec 2026.12.25: a place carries its region and what its point is of ([`066e556`](https://github.com/internetdata/sdk-swift/commit/066e556562764b70cf614a27872cbc4299742768))

### Fixes

- lookup's refusal of text that is no address no longer repeats it ([`46cc6dc`](https://github.com/internetdata/sdk-swift/commit/46cc6dcccd3361871ed462869aa9bd1a361da779))
- lookup sends no IPv4 address written with a leading zero ([`ee53032`](https://github.com/internetdata/sdk-swift/commit/ee530323d25f42a46db615d20e381a4a75271866))
- Refuse an answer that serves a null where the API allows none ([`677d20e`](https://github.com/internetdata/sdk-swift/commit/677d20ef40f9ffa9c8852fd1c81ee5fc5cc6fe18))
- Printing or dumping the client shows no API key and no login from the base URL ([`6a08a93`](https://github.com/internetdata/sdk-swift/commit/6a08a93d2ab048529187eb484b90f3802fba5100))
- No error repeats a login from the base URL, and no dump shows a PKCE verifier ([`b7d4483`](https://github.com/internetdata/sdk-swift/commit/b7d44838ef05c730efa0aa2a518a9a0fb92c58f2))
- Download: a failed transfer is an InternetDataError that holds no part of the link ([`62cdbcc`](https://github.com/internetdata/sdk-swift/commit/62cdbcc429e5b39c592921a17e3ca7e020528e79))
- Download: a redirect that is not a 302 keeps the signed link out of the error ([`0f4797e`](https://github.com/internetdata/sdk-swift/commit/0f4797eefd714e268a22808f933f18d342c9fa80))
- Download: a link to a port past 65535 is a server error, not a crash ([`1e99e48`](https://github.com/internetdata/sdk-swift/commit/1e99e48b4c369cdb7bd5cdb40e546d7ebe1e02ba))

## 4.4.4 - 2026-12-25

### Fixes

- Accept swift-crypto 5 ([`6cba36d`](https://github.com/internetdata/sdk-swift/commit/6cba36d536bbbb42834bc608a9367a1185348a1c))

## 4.4.3 - 2026-12-24

### Fixes

- Download to a file: replace the old file in one step, never remove it first ([`9938e1c`](https://github.com/internetdata/sdk-swift/commit/9938e1c7ff656db14e629e3aa7c506acd91ee6ff))
- Require swift-nio-ssl 2.37.2, swift-nio-http2 1.45.0 and swift-nio-extras 1.35.5 ([`22a36a8`](https://github.com/internetdata/sdk-swift/commit/22a36a81626865f784097b3b4e0d2b0559a32ea1))

## 4.4.2 - 2026-12-23

### Fixes

- Judge a zoned IPv6 address without its zone ([`7118dca`](https://github.com/internetdata/sdk-swift/commit/7118dca26cbc5f04d236233d3a2a465ac4f8274e))
- Cache: one entry for every spelling of an IPv6 address ([`3b388c7`](https://github.com/internetdata/sdk-swift/commit/3b388c748ce10786d5f11c7f82bc099d682f8687))
- Cache: never mix an address's answer with another's user agent ([`546f555`](https://github.com/internetdata/sdk-swift/commit/546f5559e0e4308f9f25e4e22c9f2656781b2a81))
- Refuse an address whose :: stands for no group ([`7bcd73f`](https://github.com/internetdata/sdk-swift/commit/7bcd73f1b4624e75ea67b97fc490de9b9d120791))
- Spec 2026.12.22.2: a spent quota, and is_tor as any Tor node ([`b34f679`](https://github.com/internetdata/sdk-swift/commit/b34f679628a323428c01c143f27fe315c2086275))
- Spec 2026.12.22: the 429 for a day's keyless lookups, and how sure a confidence is ([`5c3c3ac`](https://github.com/internetdata/sdk-swift/commit/5c3c3ac85e93e4dcb256c651ca36b1790a9e5a04))

## 4.4.1 - 2026-12-20

### Fixes

- Raise the swift-crypto and swift-nio floors to 4.5.1 and 2.106.0 ([`9c59019`](https://github.com/internetdata/sdk-swift/commit/9c590192cb243f731c93ca307daadd0661c6b8df))
- Re-pin the spec to 2026.12.19: other_origins items are int64 ([`2ae3cb5`](https://github.com/internetdata/sdk-swift/commit/2ae3cb5de4107f61feccc45a8b27af5ca643d2d7))

## 4.4.0 - 2026-12-16

### Features

- Read whether an address is in a place: isPlace and place ([`02edcc3`](https://github.com/internetdata/sdk-swift/commit/02edcc340f26af3a46ff747ac06bb800efd03124))
- Spec 2026.12.16: IP Place's is_place and place ([`982f1f6`](https://github.com/internetdata/sdk-swift/commit/982f1f6317af21ae563765eef5e3e91d615b2283))

### Fixes

- A capped answer's message says the organization's quota is used up ([`c7024af`](https://github.com/internetdata/sdk-swift/commit/c7024af5c7fc8ccee029adf5d5d9c5ee3391d58c))
- Spec 2026.12.14.2: what a paid plan answers, with no plan named ([`1ca546f`](https://github.com/internetdata/sdk-swift/commit/1ca546fa4fb42d58e6e05fb360a2bae15004b5f4))

## 4.3.1 - 2026-12-14

### Fixes

- Read an answer served under a 2xx status other than 200 ([`5e989ab`](https://github.com/internetdata/sdk-swift/commit/5e989ab979cf9cf9867d6b979d96c36a80156901))

## 4.3.0 - 2026-12-11

### Features

- Read the domains an organization's IP ranges are listed under: ip_ranges.domains and a range's domain ([`fc38307`](https://github.com/internetdata/sdk-swift/commit/fc383078a2044845795fbb68934cda21b3386ae7))

### Fixes

- Spec 2026.12.06: is_pubproxy names its 90-day window; list and downloads document a 503 ([`d38e3d6`](https://github.com/internetdata/sdk-swift/commit/d38e3d61b6e6b9c7938e98bf7ca97dd03ba18d24))

## 4.2.0 - 2026-12-05

### Features

- Read whether an address is an ISP proxy: isIspproxy and ispproxy ([`4b4bd03`](https://github.com/internetdata/sdk-swift/commit/4b4bd031d7156088481a07cad911e07507f2a3e1))

### Fixes

- Docs: a free key answers the basics on its quota, and examples pass a key ([`cdd18f8`](https://github.com/internetdata/sdk-swift/commit/cdd18f874dd27b5c60e2b08bb6604e9dd2cced45))

## 4.1.0 - 2026-12-03

### Features

- Add reverse_ip, reverse_asn, reverse_ns, reverse_mx and a domain's company; deprecate hosted_domains and cohosted_domains ([`0637334`](https://github.com/internetdata/sdk-swift/commit/0637334d053f867d499b9f8c11184400f8ed1449))

## 4.0.0 - 2026-11-29

### Breaking changes

- A capped answer raises quota_exceeded, and held members read nil ([`81a9469`](https://github.com/internetdata/sdk-swift/commit/81a94694ab5026226c5ad65b690dd162d263fa0a))
- Remove trialExpired: capReached is on every answer to a key ([`81a9469`](https://github.com/internetdata/sdk-swift/commit/81a94694ab5026226c5ad65b690dd162d263fa0a))
- Read the eight flags the basics leave out, Asn.type, company and abuse as nil when an answer leaves them out ([`81a9469`](https://github.com/internetdata/sdk-swift/commit/81a94694ab5026226c5ad65b690dd162d263fa0a))

## 3.5.0 - 2026-11-29

### Fixes

- Read a lookup answer without company or abuse ([`ca954c9`](https://github.com/internetdata/sdk-swift/commit/ca954c92e40d970df78a48225cb436459160908c))
- README: what a lookup without a key answers ([`e180ce7`](https://github.com/internetdata/sdk-swift/commit/e180ce703ce223107f0300101c310c808a305e25))

## 3.4.0 - 2026-11-26

### Fixes

- Read a keyless answer without the bot, carrier, satellite and service flags ([`d50b01d`](https://github.com/internetdata/sdk-swift/commit/d50b01dc25a98158ae5161083577fb540be8bbe2))

## 3.3.0 - 2026-11-25

### Features

- Send a visitor's user agent with a lookup, myIP or a batch ([`dc003c0`](https://github.com/internetdata/sdk-swift/commit/dc003c06315746d723f4e5b82c1d684e8afd31b4))

### Fixes

- Re-pin the spec to 2026.11.25: a paid member is "on a paid plan or the trial" ([`b81f0f0`](https://github.com/internetdata/sdk-swift/commit/b81f0f02e156cf99ebc45907c7b317885161e193))

## 3.2.0 - 2026-11-24

### Features

- Refuse a first_seen or last_seen that is no YYYY-MM-DD date ([`4b7d004`](https://github.com/internetdata/sdk-swift/commit/4b7d004ac3708976f99ad688b486b71349b079be))

## 3.1.1 - 2026-11-23

### Fixes

- Say what a bot's provider and provider name hold for an address that is not verified ([`b17d77a`](https://github.com/internetdata/sdk-swift/commit/b17d77a2ba1df0bcd0a77b612e72e202f2a7e942))

## 3.1.0 - 2026-11-22

### Features

- Read whether an address is a bot's, and on a paid plan whose bot it is ([`03106c5`](https://github.com/internetdata/sdk-swift/commit/03106c5f49b9d1302849eab0c0b2d0ea72c9e9c8))

## 3.0.0 - 2026-11-21

### Breaking changes

- Hand back a tier, standing, license type, format or outcome the API adds ([`a445a4b`](https://github.com/internetdata/sdk-swift/commit/a445a4b7cff3ba111b0d0ff1359dd488a8b4dab8))

### Features

- Name the SDK and its version in every request's User-Agent ([`6a0c253`](https://github.com/internetdata/sdk-swift/commit/6a0c2531c42262555daa8dfc314e1d5acc7fe969))

## 2.14.0 - 2026-11-20

### Features

- Read a paid domain answer's hosting, co-hosted domains, home page, redirects and backlinks ([`6f9bcd4`](https://github.com/internetdata/sdk-swift/commit/6f9bcd49b7a07940afe16e0b8f9ad01d277eecdf))

## 2.13.3 - 2026-11-20

### Fixes

- Re-pin the spec to 2026.11.20: the free trial without a count or period ([`690ce51`](https://github.com/internetdata/sdk-swift/commit/690ce51de1020fde77078f615441642d984fcd6e))

## 2.13.2 - 2026-11-19

### Fixes

- Cache a spent trial's or a reached cap's answer for a minute at most ([`53cb50d`](https://github.com/internetdata/sdk-swift/commit/53cb50da352c4c59c89577d1627dc03c1515e587))

## 2.13.1 - 2026-11-18

### Fixes

- Re-pin the spec to 2026.11.17 as republished: KEY_OVER_HTTP on the account 403 ([`f24a389`](https://github.com/internetdata/sdk-swift/commit/f24a38929097fb583ddadbbeff79a3590eb87185))

## 2.13.0 - 2026-11-17

### Features

- Read cap_reached on a paid answer past its overage cap ([`5843940`](https://github.com/internetdata/sdk-swift/commit/584394046a7242c9c3e6a16c086caad15b19f8a8))

## 2.12.0 - 2026-11-16

### Features

- Read an AS's rank, neighbors and hosted domains, and the plan's name ([`b6a503e`](https://github.com/internetdata/sdk-swift/commit/b6a503ee5e2ee0be1fabff88b291e5ae08fefbd7))

## 2.11.0 - 2026-11-15

### Features

- Read hosted_domains' 10 most popular domains ([`65ccbd5`](https://github.com/internetdata/sdk-swift/commit/65ccbd538cf85e2c74f0e0ae9212a29451fec818))

## 2.10.1 - 2026-11-14

### Fixes

- Re-pin the spec to 2026.11.13 as republished: the ip.lookup scope 403 ([`f53af52`](https://github.com/internetdata/sdk-swift/commit/f53af52e981b507fc991240a42d408a84f7d9056))

## 2.10.0 - 2026-11-13

### Features

- Default to api.internetdata.io, and sign in with OAuth at the apex ([`bd6b3bd`](https://github.com/internetdata/sdk-swift/commit/bd6b3bd3d2a9e7703a620ed91315b3f74af5bddc))
- Look up an address, an AS or a domain, with a cache and a batch ([`e3cf673`](https://github.com/internetdata/sdk-swift/commit/e3cf6732b050cd1c68c97ba412aa756e8a8b3536))

## 2.9.2 - 2026-11-09

### Fixes

- Re-pin the spec to 2026.11.08: the token and revoke descriptions ([`923a661`](https://github.com/internetdata/sdk-swift/commit/923a6611dd9a354c20124bb93cc8088d066ddc36))

## 2.9.1 - 2026-11-08

### Fixes

- Hand back the download link exactly as served, its escapes intact ([`f6fb610`](https://github.com/internetdata/sdk-swift/commit/f6fb610eb1397a198ce969ca26c6fa7c87bac83f))

## 2.9.0 - 2026-11-07

### Features

- Download a named build: downloadURL, download and downloadBytes take build ([`4d4d6fb`](https://github.com/internetdata/sdk-swift/commit/4d4d6fb6eb324b1be961663fcedac4a5961c1cd8))

## 2.8.5 - 2026-11-06

### Fixes

- Re-pin the spec to 2026.11.05: the download's build parameter ([`7e7e8bd`](https://github.com/internetdata/sdk-swift/commit/7e7e8bd03591106327e13f829e9c980f98f0e9fa))

## 2.8.4 - 2026-11-03

### Fixes

- Re-pin the spec to 2026.11.02: ID and IDs in its descriptions ([`f8fb736`](https://github.com/internetdata/sdk-swift/commit/f8fb736029167f94f36d4e10f39b69acbd7211f8))
- Write ID and IDs in prose, never id or ids ([`dca1e82`](https://github.com/internetdata/sdk-swift/commit/dca1e8223a72c1d29d40adb49921e45a6f799c2b))

## 2.8.3 - 2026-10-27

### Fixes

- Read dates as RFC 3339 alone, and an empty license type as unreadable ([`31dcba3`](https://github.com/internetdata/sdk-swift/commit/31dcba380f36158d0801f06c0a15d5b8a5a0da51))

## 2.8.2 - 2026-10-21

### Fixes

- Re-pin the spec to 2026.10.21: a 403 for a refused address ([`b5cc21d`](https://github.com/internetdata/sdk-swift/commit/b5cc21dd13c9ddd0a3a6aa31ff5c04e44dafe712))

## 2.8.1 - 2026-10-18

### Fixes

- Re-pin the spec to 2026.10.18: client_id_issued_at is int64 ([`9bd08ee`](https://github.com/internetdata/sdk-swift/commit/9bd08eea03de1741d48588ca5190ba73607c3fe6))

## 2.8.0 - 2026-10-18

### Features

- Add oauth.register, for RFC 7591 dynamic client registration ([`5986a54`](https://github.com/internetdata/sdk-swift/commit/5986a548158a0c548662862093adf92d3b44ffc3))

## 2.7.0 - 2026-10-17

### Features

- Re-pin the spec to 2026.10.16: dynamic client registration ([`c91a99f`](https://github.com/internetdata/sdk-swift/commit/c91a99fdb4ddf69c51f5c9610fee82673b1352de))

## 2.6.4 - 2026-10-16

### Fixes

- Re-pin the spec to 2026.10.15: three descriptions in US spelling ([`3decdd6`](https://github.com/internetdata/sdk-swift/commit/3decdd6041db9cc9ad989ed006ef9d1059c432b0))

## 2.6.3 - 2026-10-13

### Fixes

- Re-pin the spec to 2026.10.13: Open databases come with a license ([`abcc7c3`](https://github.com/internetdata/sdk-swift/commit/abcc7c328a2cf26bcb21e404d4dddc678174ff76))

## 2.6.2 - 2026-10-11

### Fixes

- Read Retry-After strictly, and an unreadable 2xx as a retried server error ([`752d103`](https://github.com/internetdata/sdk-swift/commit/752d103f930b6ec02cb69a36ab1479ef8172a786))
- Trim the API key, and refuse one holding a control character ([`2166dcc`](https://github.com/internetdata/sdk-swift/commit/2166dcc629796e3ec3973fabd708b8983873c90a))

## 2.6.1 - 2026-10-10

### Fixes

- Re-pin the spec to 2026.10.09: rotating a key needs apikeys.reveal ([`f01ea01`](https://github.com/internetdata/sdk-swift/commit/f01ea01564c9278e976ce96955389dcfabeef27d))

## 2.6.0 - 2026-10-09

### Features

- Re-pin the spec to 2026.10.08, adding the Open databases' open flag ([`dd78476`](https://github.com/internetdata/sdk-swift/commit/dd78476d871bfa88f9e0fde55962aca11dbcd456))

## 2.5.3 - 2026-10-06

### Fixes

- Wait out a Retry-After past 2^31 - 1 ms on the backoff ([`7ec7c6c`](https://github.com/internetdata/sdk-swift/commit/7ec7c6c66b120a6ae24b85078c736695f128456d))

## 2.5.2 - 2026-10-04

### Fixes

- Re-pin the spec to 2026.10.03: metadata needs no license ([`d656bc8`](https://github.com/internetdata/sdk-swift/commit/d656bc802898679488375c8f6123071d6c4dbb27))

## 2.5.1 - 2026-10-02

### Fixes

- End the device poll's wait at the code's expiry, and never crash on its interval ([`da9bedc`](https://github.com/internetdata/sdk-swift/commit/da9bedc51118e72fc0b5982128ab51e358d83ece))
- Refuse an impossible poll timeout before the first wait ([`e3bb746`](https://github.com/internetdata/sdk-swift/commit/e3bb74629e98ddd91aa18cec2b5ed5d438abaf28))

## 2.5.0 - 2026-09-30

### Features

- Add the authorization code sign-in, with PKCE ([`1fd6193`](https://github.com/internetdata/sdk-swift/commit/1fd6193eb154d94e6444d8a4fb9daaf55e83520b))

## 2.4.0 - 2026-09-27

### Features

- Re-pin the spec to 2026.09.26, adding its evaluation-sample fields ([`83eb5ca`](https://github.com/internetdata/sdk-swift/commit/83eb5cac786eb19ce216a2203c74f643d2d678cf))

## 2.3.1 - 2026-09-22

### Fixes

- Stop explaining in the docs how a private database is hidden ([`4f53f03`](https://github.com/internetdata/sdk-swift/commit/4f53f034691ebf6b2c6fb590ec54b4620d93610e))
