"""Contrôles préalables de la démo partagée. Aucune valeur secrète n'est imprimée."""
import os
import subprocess
from pathlib import Path
from time import sleep


def docker(*args):
    return subprocess.check_output(("docker", *args), text=True, timeout=15).strip()


def cpu():
    ticks = [int(value) for value in Path("/proc/stat").read_text().splitlines()[0].split()[1:9]]
    return sum(ticks), ticks[3]


def memory_mib():
    line = next(line for line in Path("/proc/meminfo").read_text().splitlines()
                if line.startswith("MemAvailable:"))
    return int(line.split()[1]) // 1024


before = cpu()
mem = memory_mib()
sleep(5)
after = cpu()
print(f"RAM disponible : {min(mem, memory_mib())} Mio")
print(f"CPU libre : {(after[1]-before[1])/(after[0]-before[0])*len(os.sched_getaffinity(0)):.2f} vCPU")

print("Filtrage RLS applicatif activé :", docker(
    "exec", "clenzy-server-prod", "sh", "-ec",
    'test "${CLENZY_SECURITY_RLS_ENABLED:-false}" = true && echo oui || echo non',
))

role = docker("exec", "clenzy-server-prod", "sh", "-ec", 'printf %s "$SPRING_DATASOURCE_USERNAME"')
url = docker("exec", "clenzy-server-prod", "sh", "-ec", 'printf %s "$SPRING_DATASOURCE_URL"')
database = url.split("?", 1)[0].rsplit("/", 1)[-1]
if not role or not database or not url.startswith("jdbc:postgresql://"):
    raise SystemExit("Impossible de confirmer le rôle et la base du PMS.")

print(docker(
    "exec", "clenzy-postgres-prod", "sh", "-ec",
    'exec psql -X -qAt -v ON_ERROR_STOP=1 -v "app_role=$1" -U "$POSTGRES_USER" -d "$2" -c "BEGIN READ ONLY" -c "$3" -c "ROLLBACK"',
    "sh", role, database,
    """SELECT 'Rôle du PMS soumis à la RLS : ' ||
       COALESCE((SELECT CASE WHEN rolsuper OR rolbypassrls THEN 'non' ELSE 'oui' END
                 FROM pg_roles WHERE rolname = current_setting('portfolio.app_role', true)), 'inconnu');"""
    .replace("current_setting('portfolio.app_role', true)",
             "'" + role.replace("'", "''") + "'")
    + """ SELECT 'Tables métier principales avec RLS forcée : ' ||
       count(*) FILTER (WHERE relrowsecurity AND relforcerowsecurity) || '/4'
       FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
       WHERE n.nspname = 'public' AND c.relname IN ('reservations','properties','guests','users');""",
))
