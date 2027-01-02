"""Control-node checks. Only emit resource names and health failures."""

import json
import os
import subprocess
import sys


def run(*args):
    return subprocess.check_output(args, text=True, timeout=25).strip()


def require(condition, message):
    if not condition:
        sys.exit(message)


def ready(item):
    return any(c["type"] == "Ready" and c["status"] == "True"
               for c in item["status"].get("conditions", []))


def check_dns(server, *, native=False):
    for name, expected in [(f"dns.{os.environ['DOMAIN_HOME']}.", os.environ["IP_PROXY"]),
                           ("example.org.", None)]:
        transport = "+tcp" if native and not expected else "+notcp"
        answers = run("dig", "@" + server, name, "A", transport,
                      "+short", "+tries=1", "+time=4").splitlines()
        require(expected in answers if expected else any(a[:1].isdigit() for a in answers),
                f"{server}: DNS failed for {name}")


def check_cluster(context, phase, host, boot, inventory, resolvers):
    def kubectl(*args):
        return run("kubectl", "--context", context, "--request-timeout=15s", *args)

    def get(resources, *scope):
        return json.loads(kubectl("get", resources, *scope, "-o", "json"))["items"]

    require(kubectl("get", "--raw=/readyz") == "ok", "API not ready")
    nodes = {n["metadata"]["name"]: n for n in get("nodes")}
    require(nodes.keys() == inventory.keys(), "Kubernetes nodes differ from inventory")
    for name, node in nodes.items():
        ips = [a["address"] for a in node["status"]["addresses"] if a["type"] == "InternalIP"]
        require(inventory[name] in ips and ready(node), f"{name}: wrong IP or not Ready")
        cordoned = name == host and phase in ("drained", "returning")
        require(node["spec"].get("unschedulable", False) == cordoned, f"{name}: unexpected cordon")
    require(nodes[host]["status"]["nodeInfo"]["bootID"] == boot, f"{host}: boot ID mismatch")
    # Use the full inventory even when maintenance is limited to a single Pi.
    require(len(set(resolvers)) == 2, "Expected two independent DNS resolvers")
    for resolver in resolvers:
        if phase in ("before", "drained") and resolver == host:
            continue
        check_dns(inventory[resolver], native=True)
    if phase == "returning":
        return
    if phase == "before":
        for orphan in get("orphans.longhorn.io", "-n", "longhorn-system"):
            spec = orphan["spec"]
            if spec["nodeID"] == host and spec["orphanType"] in ("engine-instance", "replica-instance"):
                sys.exit(f"{host}: Longhorn {spec['orphanType']} awaiting cleanup: {orphan['metadata']['name']}")
    check_dns(os.environ["IP_DNS"])
    if phase == "drained":
        return

    volumes = get("volumes.longhorn.io", "-n", "longhorn-system")
    require(volumes, "No Longhorn volumes found")
    for volume in volumes:
        require(volume["status"].get("robustness") == "healthy",
                "Unhealthy Longhorn volume: " + volume["metadata"]["name"])
    workloads = get("pods,deployments,statefulsets,daemonsets", "-A")
    require(workloads, "No workloads found")
    for item in workloads:
        meta, status = item["metadata"], item["status"]
        name = meta["namespace"] + "/" + meta["name"]
        if item["kind"] == "Pod":
            require(status.get("phase") == "Succeeded" or (ready(item) and not meta.get("deletionTimestamp")),
                    f"{name}: pod not ready")
        else:
            desired = status.get("desiredNumberScheduled", item["spec"].get("replicas", 1))
            actual = status.get("numberReady", status.get("readyReplicas", 0))
            require(actual == desired, f"{name}: {actual}/{desired} ready")


if __name__ == "__main__":
    context, phase, host, boot, inventory, resolvers = sys.argv[1:]
    check_cluster(context, phase, host, boot, json.loads(inventory), json.loads(resolvers))
