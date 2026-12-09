"""Test real SQL functions in a disposable database, never production."""
import os
import subprocess
from pathlib import Path
from asesores_finanzas_ci import source, function
ROOT = Path(__file__).resolve().parents[1]
if os.environ.get("PGDATABASE") != "monolithe_horarios_ci" or os.environ.get("PGHOST") not in {"localhost", "127.0.0.1"}:
    raise RuntimeError("Solo base desechable monolithe_horarios_ci")
ddl = source(289)
jornadas = ddl[ddl.index("CREATE TABLE sgi_asesores_privado.jornadas"):ddl.index("CREATE TABLE sgi_asesores_privado.asistencias")]
# Roles are cluster-wide and may already exist from the financial test.
fixture = (ROOT/"tests/fixtures/asesores_horarios_299_fixture.sql").read_text()
subprocess.run(["psql","-v","ON_ERROR_STOP=1"], input="\n".join([fixture,jornadas,function(289,"public.sp_asesores_jornada_v1"),source(298),source(299),(ROOT/"tests/asesores_horarios_298_pg_test.sql").read_text(),(ROOT/"tests/asesores_horarios_299_pg_test.sql").read_text()]), text=True, check=True)
