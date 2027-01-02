"""Technitium 15 membership checks and one-time bootstrap."""

import hashlib
import ipaddress
import ssl
import subprocess


class ConfigError(Exception):
    pass


def certificate(address):
    # Public certificate only. Authentication comes from the SSH channel.
    pem = ssl.get_server_certificate((address, 53443), timeout=5)
    return hashlib.sha256(ssl.PEM_cert_to_DER_cert(pem)).hexdigest()


def local_spki():
    pem = ssl.get_server_certificate(("127.0.0.1", 53443), timeout=5)
    key = subprocess.check_output(["openssl", "x509", "-pubkey", "-noout"], input=pem.encode())
    der = subprocess.check_output(["openssl", "pkey", "-pubin", "-outform", "DER"], input=key)
    return hashlib.sha256(der).hexdigest()


def membership(client, p):
    state = client.call("admin/cluster/state")
    node, domain = p["node"], p["domain"]
    if not state["clusterInitialized"]:
        if state["dnsServerDomain"].split(".")[0] != node:
            raise ConfigError("Unexpected standalone DNS server name")
        return {}
    if state["clusterDomain"] != domain or state["dnsServerDomain"] != f"{node}.{domain}":
        raise ConfigError("Unexpected cluster or local identity")
    nodes = {}
    for peer in state["clusterNodes"]:
        name = peer["name"].split(".")[0]
        role = "Primary" if name == p["primary"] else "Secondary"
        if (name not in p["members"] or name in nodes or peer["name"] != f"{name}.{domain}"
                or peer["type"] != role or peer["ipAddresses"] != [p["members"][name]]
                or (peer["state"] == "Self") != (name == node)):
            raise ConfigError("Unexpected cluster member, role or address; refusing changes")
        nodes[name] = peer
    if node not in nodes or p["primary"] not in nodes:
        raise ConfigError("Cluster lacks the expected primary or local member")
    return nodes


def join(client, p):
    primary = p["primary"]
    address = str(ipaddress.IPv4Address(p["members"][primary]))
    # initJoin has no certificate pin option. Redirect only the bootstrap HTTPS
    # connection, never DNS transfers. Reject any packets that miss the redirect.
    rules = f"""
table ip technitium_join {{
  chain redirect_https {{
    type nat hook output priority -110; policy accept;
    ip daddr {address} tcp dport 53443 redirect to :45343
  }}
  chain prevent_direct {{
    type filter hook output priority -5; policy accept;
    ip daddr {address} tcp dport 53443 reject
  }}
}}
"""
    nft = "/usr/sbin/nft"
    subprocess.run([nft, "-f", "-"], input=rules.encode(), check=True)
    try:
        if certificate(address) != p["primary_pin"]:
            raise ConfigError("Forwarded certificate does not match the primary's SSH identity")
        client.call("admin/cluster/initJoin", {
            "secondaryNodeIpAddresses": p["members"][p["node"]],
            "primaryNodeUrl": f"https://{primary}.{p['domain']}:53443/",
            "primaryNodeIpAddress": address,
            "primaryNodeUsername": "admin",
            "primaryNodePassword": p["password"],
            "ignoreCertificateErrors": True,
        })
    finally:
        subprocess.run([nft, "delete", "table", "ip", "technitium_join"], check=True)


def records(client, zone):
    return client.call("zones/records/get", {"domain": zone, "zone": zone, "listZone": True})["records"]


def verify(client, p, zones, nodes):
    domain, home = p["domain"], p["zone"]
    catalog = "cluster-catalog." + domain
    primary = p["node"] == p["primary"]
    for name in (domain, catalog, home):
        zone = zones.get(name, {})
        if not zone or zone.get("disabled") or zone.get("notifyFailed") or zone.get("syncFailed"):
            raise ConfigError(f"Zone missing, disabled or failing to sync: {name}")
        if not primary and (zone.get("isExpired", True) or not zone.get("expiry")):
            raise ConfigError(f"Secondary zone has no valid expiry: {name}")
    if zones[home]["type"] != ("Primary" if primary else "Secondary") or zones[home].get("catalog") != catalog:
        raise ConfigError("Home zone is not an active catalog member")
    cluster_records = records(client, domain)
    pins = {}
    for name, address in p["members"].items():
        fqdn = f"{name}.{domain}"
        ips = [r["rData"]["ipAddress"] for r in cluster_records
               if r["name"] == fqdn and r["type"] in ("A", "AAAA") and not r.get("disabled")]
        tls = [r["rData"] for r in cluster_records if r["type"] == "TLSA"
               and r["name"] == "_53443._tcp." + fqdn and not r.get("disabled")]
        if (ips != [address] or len(tls) != 1 or tls[0]["certificateUsage"] != "DANE-EE"
                or tls[0]["selector"] != "SPKI" or tls[0]["matchingType"] != "SHA2-256"):
            raise ConfigError(f"Unexpected address or DANE-EE record for {fqdn}")
        pins[name] = tls[0]["certificateAssociationData"].lower()
    if pins[p["node"]] != local_spki():
        raise ConfigError("Local TLSA does not match the active HTTPS public key")
    data = records(client, home)
    soa = next(r["rData"] for r in data if r["type"] == "SOA")
    addresses = sorted((r["name"], r["rData"]["ipAddress"], r["ttl"]) for r in data
                       if r["type"] == "A" and not r.get("disabled"))
    return dict(ids={k: v["id"] for k, v in nodes.items()}, pins=pins, serial=soa["serial"],
                addresses=addresses, expiry=zones[home].get("expiry", "primary"))


def cluster(client, p, check):
    op, node, domain = p["operation"], p["node"], p["domain"]
    primary = node == p["primary"]
    nodes = membership(client, p)
    zones = {z["name"]: z for z in client.call("zones/list")["zones"]}
    home = p["zone"]
    catalog = "cluster-catalog." + domain
    if primary:
        zone = zones.get(home, {})
        if zone.get("type") != "Primary" or zone.get("disabled") or zone.get("catalog") not in (None, "", catalog):
            raise ConfigError("Expected an active home primary without a competing catalog")
    if not nodes and (domain in zones or catalog in zones or (not primary and home in zones)):
        raise ConfigError("Standalone zone conflicts with cluster initialization")
    settings = client.call("settings/get")
    listeners = ["127.0.0.1", p["members"][node]]
    if (settings["webServiceLocalAddresses"] not in (listeners, listeners[:1])
            or settings["webServiceHttpPort"] != 5380 or settings["webServiceTlsPort"] != 53443
            or settings.get("webServiceHttpToTlsRedirect") or settings.get("webServiceEnableHttp3")
            or settings.get("proxy")):
        raise ConfigError("Unexpected management listeners, redirect or proxy")
    desired = dict(webServiceLocalAddresses=listeners, webServiceEnableTls=True,
                   webServiceUseSelfSignedTlsCertificate=True)
    listen = any(settings[k] != v for k, v in desired.items())
    changes = []
    if listen:
        changes.append("Protect ports and enable peer HTTPS")
    if not nodes:
        changes.append(("Initialize " if primary else "Join ") + domain)
    if primary and zones[home].get("catalog") != catalog:
        changes.append("Register " + home + " in " + catalog)
    if op == "inspect" or check:
        return dict(changed=bool(changes), changes=changes, nodes=sorted(nodes),
                    ids={k: v["id"] for k, v in nodes.items()})
    if op == "listen":
        if listen:
            client.call("settings/set", desired)
        return dict(changed=listen)
    if listen:
        raise ConfigError("Peer HTTPS is not ready")
    if op == "init" and primary:
        if not nodes:
            client.call("admin/cluster/init", {"clusterDomain": domain, "primaryNodeIpAddresses": p["members"][node]})
        return dict(changed=not nodes, pin=certificate("127.0.0.1"))
    if op == "join" and not primary and not nodes:
        join(client, p)
        return dict(changed=True)
    if nodes.keys() != p["members"].keys() or any(n["state"] not in ("Self", "Connected") for n in nodes.values()):
        raise ConfigError("Waiting for both direct cluster connections")
    if op == "connected":
        return dict(changed=False)
    if op == "catalog" and primary:
        if changes:
            client.call("zones/options/set", {"zone": home, "catalog": catalog})
        return dict(changed=bool(changes))
    if op == "verify":
        return dict(changed=False, **verify(client, p, zones, nodes))
    raise ConfigError("Invalid operation for this node")
