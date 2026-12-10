"""Load the real financial functions into a disposable synthetic PostgreSQL schema.
The fixture replaces only permissions and commercial eligibility/normalization adapters.
Never connect this harness to a production database.
"""
import os
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MIG = ROOT / "migrations"
def source(n):
    paths = list(MIG.glob(f"{n}_*.sql"))
    if len(paths) != 1:
        raise RuntimeError(f"Migration {n}: {len(paths)} files")
    return paths[0].read_text(encoding="utf-8")
def function(n, name):
    pattern = r"CREATE(?: OR REPLACE)? FUNCTION\s+" + re.escape(name) + r"\([^;]*?\bAS\s+(\$[A-Za-z_0-9]*\$).*?\1\s*;"
    matches = list(re.finditer(pattern, source(n), re.I | re.S))
    if len(matches) != 1:
        raise RuntimeError(f"{name}: {len(matches)} matches")
    return matches[0].group(0)
def main():
    if os.environ.get("PGDATABASE") != "monolithe_asesores_ci" or os.environ.get("PGHOST") not in {"localhost", "127.0.0.1"}:
        raise RuntimeError("Solo base local desechable monolithe_asesores_ci")
    s = source(291)
    ddl = s[s.index("CREATE TABLE sgi_asesores_privado.fin_evidencias"):s.index("CREATE OR REPLACE FUNCTION public.sp_asesores_fin_cuenta_v1")]
    functions = [
        (287, "sgi_asesores_privado.anulacion_bloqueante"),
        (287, "sgi_asesores_privado.guard_egreso_comision"),
        (287, "public.sp_asesores_recuperacion_decidir_v1"),
        (288, "sgi_asesores_privado.evento_anulacion_comisiones"),
        (290, "sgi_asesores_privado.fin_quincena"),
        (290, "sgi_asesores_privado.periodo_valido"),
        (290, "sgi_asesores_privado.bono_resultado"),
        (291, "sgi_asesores_privado.desembolso_comision"),
        (291, "sgi_asesores_privado.preliquidar"),
        (290, "public.sp_asesores_liquidacion_revisar_v1"),
        (290, "sgi_asesores_privado.observar_liquidacion"),
        (290, "sgi_asesores_privado.liquidacion_cambio_fuente"),
        (291, "public.sp_asesores_fin_cuenta_v1"),
        (291, "public.sp_asesores_fin_evidencia_v1"),
        (291, "public.sp_asesores_fin_evidencia_leer_v1"),
        (291, "sgi_asesores_privado.fin_validar_liq"),
        (291, "public.sp_asesores_fin_registrar_v1"),
        (291, "public.sp_asesores_fin_decidir_v1"),
        (291, "sgi_asesores_privado.guard_liq_finanzas"),
        (291, "sgi_asesores_privado.guard_mov_asesor"),
    ]
    triggers = """
    CREATE TRIGGER trg_guard_mov_asesor BEFORE INSERT OR UPDATE OR DELETE ON public.fin_movimientos FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_mov_asesor();
    CREATE TRIGGER trg_asesores_guard_egreso BEFORE INSERT OR UPDATE OR DELETE ON public.fin_movimientos FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_egreso_comision();
    CREATE TRIGGER trg_liq_guard_egreso BEFORE INSERT OR UPDATE OF id_comision,id_estado_movimiento_financiero,monto ON public.fin_movimientos FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_liq_egreso();
    CREATE TRIGGER trg_guard_liq_finanzas BEFORE UPDATE ON sgi_asesores_privado.liquidaciones FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_liq_finanzas();
    CREATE TRIGGER trg_asesores_guard_comision_anulacion BEFORE INSERT OR UPDATE ON public.com_comisiones FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_comision_anulacion();
    CREATE TRIGGER trg_asesores_anulacion AFTER INSERT OR UPDATE OF estado ON public.crm_solicitudes_anulacion FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.evento_anulacion_comisiones();
    CREATE TRIGGER trg_liq_anulacion AFTER INSERT OR UPDATE OF estado ON public.crm_solicitudes_anulacion FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.liquidacion_cambio_fuente();
    CREATE TRIGGER trg_liq_comision AFTER UPDATE ON public.com_comisiones FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.liquidacion_cambio_fuente();
    CREATE TRIGGER trg_liq_asistencia AFTER INSERT OR UPDATE ON sgi_asesores_privado.asistencias FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.liquidacion_cambio_fuente();
    """
    setup = ["BEGIN;", (ROOT/"tests/fixtures/asesores_finanzas_294_fixture.sql").read_text(), ddl]
    setup += [function(n,name) for n,name in functions]
    setup += [source(294), triggers, "COMMIT;"]
    subprocess.run(["psql","-v","ON_ERROR_STOP=1"],input="\n".join(setup),text=True,check=True)
    subprocess.run(["psql","-v","ON_ERROR_STOP=1","-f",str(ROOT/"tests/asesores_finanzas_294_pg_test.sql")],check=True)
    subprocess.run(["psql","-v","ON_ERROR_STOP=1","-f",str(next(MIG.glob("301_*.sql")))],check=True)
    subprocess.run(["psql","-v","ON_ERROR_STOP=1","-f",str(ROOT/"tests/asesores_finanzas_retenciones_301_pg_test.sql")],check=True)
    subprocess.run(["psql","-v","ON_ERROR_STOP=1","-f",str(next(MIG.glob("302_*.sql")))],check=True)
    subprocess.run(["psql","-v","ON_ERROR_STOP=1","-f",str(ROOT/"tests/asesores_finanzas_retenciones_302_pg_test.sql")],check=True)
    subprocess.run(["psql","-v","ON_ERROR_STOP=1","-f",str(ROOT/"tests/fixtures/asesores_retenciones_303_fixture.sql")],check=True)
    subprocess.run(["psql","-v","ON_ERROR_STOP=1","-f",str(next(MIG.glob("303_*.sql")))],check=True)
    subprocess.run(["psql","-v","ON_ERROR_STOP=1","-f",str(next(MIG.glob("304_*.sql")))],check=True)
    subprocess.run(["psql","-v","ON_ERROR_STOP=1","-f",str(ROOT/"tests/asesores_finanzas_retenciones_303_pg_test.sql")],check=True)
    setup_incidencias = [(ROOT/"tests/fixtures/asesores_incidencias_305_fixture.sql").read_text(), function(289,"public.sp_asesores_asistencia_registrar_v1"),function(289,"public.sp_asesores_asistencia_decidir_v1"), source(305),source(306)]
    subprocess.run(["psql","-v","ON_ERROR_STOP=1"],input="\n".join(setup_incidencias),text=True,check=True)
    subprocess.run(["psql","-v","ON_ERROR_STOP=1","-f",str(ROOT/"tests/asesores_incidencias_306_pg_test.sql")],check=True)
    subprocess.run(["psql","-v","ON_ERROR_STOP=1"],input="ALTER TABLE public.fin_cuentas_financieras ADD COLUMN codigo text,ADD COLUMN nombre text;\nINSERT INTO public.fin_cuentas_financieras(id_cuenta_financiera,id_moneda,activo,permite_egresos,permite_ingresos,codigo,nombre) VALUES(99,1,true,false,true,'DEMO-BANCO-PEN-01','SGI-Monolithe - Banco DEMO');\nINSERT INTO public.fin_movimientos(id_cuenta_financiera,id_estado_movimiento_financiero,codigo,monto) VALUES(99,2,'CI-DEMO',500);\n",text=True,check=True)
    subprocess.run(["psql","-v","ON_ERROR_STOP=1","-f",str(next(MIG.glob("307_*.sql")))],check=True)
    subprocess.run(["psql","-v","ON_ERROR_STOP=1","-f",str(next(MIG.glob("308_*.sql")))],check=True)
    subprocess.run(["psql","-v","ON_ERROR_STOP=1","-f",str(ROOT/"tests/asesores_configuracion_308_pg_test.sql")],check=True)
    subprocess.run(["psql","-v","ON_ERROR_STOP=1","-f",str(ROOT/"tests/asesores_simplificacion_309_pg_test.sql")],check=True)
if __name__ == "__main__":
    main()
