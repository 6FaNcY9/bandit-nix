"""Small Paperless-ngx API client (loopback, token of the service user)."""
import json
import urllib.error
import urllib.parse
import urllib.request
import uuid


class Papier:
    def __init__(self, url, token):
        self.url, self.token = url.rstrip("/"), token

    def _anfrage(self, pfad, daten=None, typ=None, timeout=60):
        kopf = {"Authorization": "Token " + self.token, "Accept": "application/json; version=9"}
        if typ:
            kopf["Content-Type"] = typ
        with urllib.request.urlopen(urllib.request.Request(self.url + pfad, data=daten, headers=kopf), timeout=timeout) as r:
            return r.read()

    def json(self, pfad, daten=None):
        roh = self._anfrage(pfad, None if daten is None else json.dumps(daten).encode(), None if daten is None else "application/json")
        return json.loads(roh)

    def tags(self):
        return {t["id"]: t["name"] for t in self.json("/api/tags/?page_size=1000")["results"]}

    def tag_id(self, name):
        for i, n in self.tags().items():
            if n.lower() == name.lower():
                return i
        return self.json("/api/tags/", {"name": name})["id"]

    def neue(self, bekannt):
        """Documents that are not in `bekannt`, oldest first."""
        out, seite = [], 1
        while True:
            a = self.json(f"/api/documents/?ordering=-id&page_size=100&page={seite}")
            out += [d for d in a["results"] if d["id"] not in bekannt]
            if not a.get("next"):
                return sorted(out, key=lambda d: d["id"])
            seite += 1

    def original(self, did):
        return self._anfrage(f"/api/documents/{did}/download/?original=true", timeout=120)

    def dokument(self, did):
        return self.json(f"/api/documents/{did}/")

    def hochladen(self, name, inhalt, titel, tag, typ="application/pdf"):
        grenze = uuid.uuid4().hex
        teile = [f'--{grenze}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'.encode()
                 for k, v in (("title", titel), ("tags", self.tag_id(tag)))]
        name = name.replace('"', "").replace("\r", "").replace("\n", "")
        teile.append(f'--{grenze}\r\nContent-Disposition: form-data; name="document"; filename="{name}"\r\nContent-Type: {typ}\r\n\r\n'.encode()
                     + inhalt + f"\r\n--{grenze}--\r\n".encode())
        self._anfrage("/api/documents/post_document/", b"".join(teile), f"multipart/form-data; boundary={grenze}")
