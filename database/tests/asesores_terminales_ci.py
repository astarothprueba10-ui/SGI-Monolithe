"""Ejecuta la migración 300 completa con dependencias sintéticas, nunca producción."""
import os
import subprocess
from asesores_finanzas_ci import ROOT, source, function
if os.environ.get("PGDATABASE") != "monolithe_terminales_ci" or os.environ.get("PGHOST") not in {"localhost", "127.0.0.1"}:
    raise RuntimeError("Solo base local desechable monolithe_terminales_ci")
src = source(296)
ddl = src[src.index("CREATE TABLE sgi_asesores_privado.sedes_asistencia("):src.index("CREATE FUNCTION sgi_asesores_privado.distancia_asistencia(")]
parts = [(ROOT/"tests/fixtures/asesores_terminales_300_fixture.sql").read_text(),ddl,function(296,"sgi_asesores_privado.distancia_asistencia"),function(296,"sgi_asesores_privado.validar_gps"),function(296,"public.sp_asesores_qr_v1"),function(296,"public.sp_asesores_marcar_v1"),source(300),(ROOT/"tests/asesores_terminales_300_pg_test.sql").read_text()]
subprocess.run(["psql","-v","ON_ERROR_STOP=1"], input="\n".join(parts), text=True, check=True)
