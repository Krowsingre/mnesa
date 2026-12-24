"""Prints the Apple team ID for a bundle ID, using the App Store Connect key in the environment."""
import json, os, sys, time, urllib.parse, urllib.request
import jwt

token = jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": int(time.time()), "exp": int(time.time()) + 600, "aud": "appstoreconnect-v1"},
                   os.environ["ASC_KEY_P8"], algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"]})
query = urllib.parse.urlencode({"filter[identifier]": sys.argv[1]})
request = urllib.request.Request("https://api.appstoreconnect.apple.com/v1/bundleIds?" + query, headers={"Authorization": "Bearer " + token})
match = [b for b in json.load(urllib.request.urlopen(request))["data"] if b["attributes"]["identifier"] == sys.argv[1]]
if not match:
    sys.exit("Bundle ID " + sys.argv[1] + " is not registered for this team.")
print(match[0]["attributes"]["seedId"])
