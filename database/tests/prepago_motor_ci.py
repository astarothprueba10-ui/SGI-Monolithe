"""Carga solo funciones matematicas reales desde migraciones; no usa el esquema productivo."""
import os
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / "migrations"
FUNCTIONS = [
    (226, "fn_prepago_devengo_prorrata_v1"),
    (229, "fn_prepago_proyeccion_fecha_v1"),
    (233, "fn_prepago_validar_resultado_v1"),
    (239, "fn_prepago_proyeccion_fecha_v2"),
    (260, "fn_prepago_proyeccion_tea_v3"),
    (260, "fn_fin_tcea_flujos_v1"),
    (265, "fn_prepago_proyectar_periodo_cubierto_v1"),
    (265, "fn_prepago_validar_origen_v1"),
    (265, "fn_prepago_continuar_proyeccion_v1"),
    (263, "fn_prepago_liquidacion_capital_v1"),
]

def extract(number: int, name: str) -> str:
    files = list(ROOT.glob(f"{number}_*.sql"))
    if len(files) != 1:
        raise RuntimeError(f"Migration {number}: expected one file")
    source = files[0].read_text(encoding="utf-8")
    pattern = (
        r"CREATE(?: OR REPLACE)? FUNCTION sgi_finanzas_privado\."
        + re.escape(name) + r"\([^;]*?\bAS\s+(\$[A-Za-z_0-9]*\$).*?\1\s*;"
    )
    matches = list(re.finditer(pattern, source, re.IGNORECASE | re.DOTALL))
    if len(matches) != 1:
        raise RuntimeError(f"{name}: expected one function, got {len(matches)}")
    return matches[0].group(0)

def main() -> None:
    if os.environ.get("PGDATABASE") != "monolithe_motor_ci" or os.environ.get("PGHOST") not in {"localhost", "127.0.0.1"}:
        raise RuntimeError("Solo base local desechable monolithe_motor_ci")
    statements = ["BEGIN;", "CREATE SCHEMA sgi_finanzas_privado;"]
    roles = ["anon", "authenticated", "service_role", "sigi_app_user", "sgi_backend_user"]
    statements += [f"CREATE ROLE {r} NOLOGIN;" for r in roles]
    statements += [extract(number, name) for number, name in FUNCTIONS]
    statements += ["REVOKE ALL ON ALL FUNCTIONS IN SCHEMA sgi_finanzas_privado FROM PUBLIC, " + ", ".join(roles) + ";", "COMMIT;"]
    subprocess.run(["psql", "-v", "ON_ERROR_STOP=1"], input="\n".join(statements), text=True, check=True)

if __name__ == "__main__":
    main()
