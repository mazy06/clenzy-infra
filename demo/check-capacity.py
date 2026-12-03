"""Compare les plafonds Compose de la démo et la marge disponible sur le VPS."""
import json
import os
import re
import sys
import time
from pathlib import Path

MIB = 1024 * 1024
RESERVE_MIB = 1024
RESERVE_CPU = 0.5


def memory_mib(value):
    match = re.fullmatch(r"(\d+)([kmgt]?)(?:i?b)?", str(value).strip().lower())
    if not match:
        raise ValueError(f"Limite mémoire Compose invalide : {value}")
    scale = " kmgt".find(match[2]) if match[2] else 0
    return int(match[1]) * 1024 ** scale / MIB


def budget(services):
    if not services:
        raise ValueError("Aucun service de démonstration dans la configuration Compose.")
    memory, cpu = 0, 0
    for name, service in services.items():
        limit = memory_mib(service.get("mem_limit"))
        cores = float(service.get("cpus", 0))
        if not limit or cores <= 0:
            raise ValueError(f"Plafonds mémoire et CPU requis pour {name}.")
        memory += limit
        cpu += cores
    return memory + RESERVE_MIB, cpu + RESERVE_CPU


def available_memory():
    for line in Path("/proc/meminfo").read_text().splitlines():
        if line.startswith("MemAvailable:"):
            return int(line.split()[1]) / 1024
    raise ValueError("MemAvailable est indisponible sur ce VPS.")


def cpu_counters():
    values = tuple(map(int, Path("/proc/stat").read_text().splitlines()[0].split()[1:9]))
    return sum(values), values[3]


def available_cpu(before, after, cores):
    elapsed = after[0] - before[0]
    idle = after[1] - before[1]
    if elapsed <= 0 or not 0 <= idle <= elapsed:
        raise ValueError("Échantillon CPU invalide.")
    return idle / elapsed * cores


def main(args):
    if args == ['--budget']:
        memory_needed, cpu_needed = budget(json.load(sys.stdin)["services"])
        print(f"{memory_needed:.0f} {cpu_needed:.2f}")
        return
    if not args:
        memory_needed, cpu_needed = budget(json.load(sys.stdin)["services"])
    elif len(args) == 3 and args[0] == '--required':
        memory_needed, cpu_needed = map(float, args[1:])
        if not memory_needed > 0 or not cpu_needed > 0:
            raise ValueError("Seuils de capacité invalides.")
    else:
        raise ValueError("Arguments du contrôle de capacité invalides.")
    before = cpu_counters()
    memory_before = available_memory()
    time.sleep(5)
    memory_free = min(memory_before, available_memory())
    cpu_free = available_cpu(before, cpu_counters(), len(os.sched_getaffinity(0)))
    print(f"RAM disponible {memory_free:.0f} Mio, minimum {memory_needed:.0f} Mio")
    print(f"CPU libre {cpu_free:.2f} vCPU, minimum {cpu_needed:.2f} vCPU, mesure sur 5 s")
    if memory_free < memory_needed or cpu_free < cpu_needed:
        raise ValueError("Marge insuffisante pour lancer la démo à côté du staging.")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (OSError, KeyError, TypeError, ValueError) as error:
        sys.exit(f"Contrôle préalable bloqué : {error}")
