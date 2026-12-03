"""Instantanés de ressources du VPS et des conteneurs du staging, en lecture seule."""
import os
import shutil
import subprocess
import time
from pathlib import Path

SERVICES = ("nginx", "postgres", "redis", "kafka", "keycloak", "libreoffice", "server", "client")


def read_mem():
    lines = Path("/proc/meminfo").read_text().splitlines()
    return {name.rstrip(":"): int(value) // 1024 for name, value, *_ in [line.split() for line in lines]}


def read_cpu():
    values = tuple(map(int, Path("/proc/stat").read_text().splitlines()[0].split()[1:9]))
    return sum(values), values[3]


running = set(subprocess.check_output(["docker", "ps", "--format", "{{.Names}}"], text=True).splitlines())
names = [f"clenzy-{service}-prod" for service in SERVICES if f"clenzy-{service}-prod" in running]
assert "clenzy-server-prod" in names and "clenzy-client-prod" in names, "Services du staging introuvables."
print(f"Machine : {len(os.sched_getaffinity(0))} vCPU ; {read_mem()['MemTotal']} Mio de RAM")
print(f"Espace libre sur la racine : {shutil.disk_usage('/').free // (1024 ** 3)} Gio")
cpu_before = read_cpu()
for sample in range(1, 4):
    print(f"Échantillon {sample} : {read_mem()['MemAvailable']} Mio de RAM disponibles")
    values = subprocess.check_output(
        ["docker", "stats", "--no-stream", "--format", "{{.Name}}|{{.MemUsage}}|{{.CPUPerc}}", *names],
        text=True,
    )
    print(values, end="")
    if sample < 3:
        time.sleep(8)
cpu_after = read_cpu()
idle_fraction = (cpu_after[1] - cpu_before[1]) / (cpu_after[0] - cpu_before[0])
print(f"CPU libre moyen sur la série : {idle_fraction * len(os.sched_getaffinity(0)):.2f} vCPU")
