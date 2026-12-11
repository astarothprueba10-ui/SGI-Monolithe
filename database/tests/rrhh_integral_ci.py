"""Ejecuta 328/329/330/331/332/333/334/335 contra un esquema local sintético, nunca Supabase."""
import os
import subprocess
from asesores_finanzas_ci import ROOT, source, function

if os.environ.get("PGDATABASE") != "monolithe_rrhh_integral_ci" or os.environ.get("PGHOST") not in {"localhost", "127.0.0.1"}:
    raise RuntimeError("Solo base desechable local")

def block(n, start, end):
    s = source(n)
    return s[s.index(start):s.index(end, s.index(start))]

parts = [
    (ROOT / "tests/fixtures/rrhh_integral_fixture.sql").read_text(),
    block(283, "CREATE SCHEMA IF NOT EXISTS sgi_asesores_privado", "INSERT INTO public.seg_permisos"),
    block(284, "ALTER TABLE sgi_asesores_privado.condiciones_laborales ADD COLUMN", "CREATE OR REPLACE FUNCTION public.sp_asesores_fundamentos_listar_v1"),
    block(289, "CREATE TABLE sgi_asesores_privado.jornadas", "CREATE OR REPLACE FUNCTION public.sp_asesores_jornada_v1"),
    block(290, "CREATE TABLE sgi_asesores_privado.bonos", "CREATE OR REPLACE FUNCTION sgi_asesores_privado.fin_quincena"),
    block(296, "CREATE TABLE sgi_asesores_privado.sedes_asistencia", "CREATE FUNCTION sgi_asesores_privado.distancia_asistencia"),
    function(296, "sgi_asesores_privado.distancia_asistencia"),
    function(296, "sgi_asesores_privado.validar_gps"),
    block(297, "CREATE TABLE sgi_asesores_privado.marcaciones_validaciones", "CREATE FUNCTION public.sp_asesores_validar_marcaciones_v1"),
    block(298, "ALTER TABLE sgi_asesores_privado.jornadas", "CREATE FUNCTION public.sp_asesores_jornada_v2"),
    block(299, "ALTER TABLE sgi_asesores_privado.jornadas", "CREATE OR REPLACE FUNCTION public.sp_asesores_jornada_v2"),
    block(300, "CREATE TABLE sgi_asesores_privado.terminales_asistencia", "CREATE FUNCTION public.sp_asesores_terminal_alta_v1"),
    block(324, "CREATE SCHEMA rrhh_contratos_privado", "ALTER TABLE public.rrhh_trabajadores ADD COLUMN"),
    block(324, "CREATE TABLE rrhh_contratos_privado.contratos", "CREATE FUNCTION rrhh_contratos_privado.validar("),
    (ROOT / "tests/fixtures/rrhh_integral_adapters.sql").read_text(),
    function(285, "sgi_asesores_privado.previsualizar"),
    function(290, "sgi_asesores_privado.fin_quincena"),
    function(290, "sgi_asesores_privado.periodo_valido"),
    function(291, "sgi_asesores_privado.preliquidar"),
    block(305, "CREATE TABLE sgi_asesores_privado.politicas_incidencias", "COMMIT;"),
    (ROOT / "tests/fixtures/rrhh_incidencias_adapters.sql").read_text(),
    source(328),
    source(329),
    source(330),
    source(331),
    (ROOT / "tests/fixtures/rrhh_liquidaciones_adapters.sql").read_text(),
    function(290, "public.sp_asesores_liquidaciones_listar_v1"),
    function(290, "public.sp_asesores_bono_anular_v1"),
    function(290, "public.sp_asesores_liquidacion_decidir_v1"),
    source(332),
    (ROOT / "tests/rrhh_integral_cases.sql").read_text(),
    (ROOT / "tests/rrhh_regularizacion_cases.sql").read_text(),
    (ROOT / "tests/rrhh_incidencias_cases.sql").read_text(),
    (ROOT / "tests/rrhh_liquidaciones_cases.sql").read_text(),
    (ROOT / "tests/fixtures/rrhh_finanzas_adapters.sql").read_text(),
    block(291, "CREATE TABLE sgi_asesores_privado.fin_evidencias", "CREATE OR REPLACE FUNCTION public.sp_asesores_fin_cuenta_v1"),
    function(291, "sgi_asesores_privado.guard_liq_finanzas"),
    function(291, "sgi_asesores_privado.guard_mov_asesor"),
    "CREATE TRIGGER trg_guard_liq_finanzas BEFORE UPDATE ON sgi_asesores_privado.liquidaciones FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_liq_finanzas();",
    "CREATE TRIGGER trg_guard_mov_asesor BEFORE INSERT OR UPDATE OR DELETE ON public.fin_movimientos FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_mov_asesor();",
    source(333),
    (ROOT / "tests/rrhh_finanzas_cases.sql").read_text(),
    source(334),
    (ROOT / "tests/rrhh_sedes_cases.sql").read_text(),
    "CREATE TABLE public.ven_contratos(id_contrato bigint PRIMARY KEY,id_venta bigint,fecha_firma date);",
    source(335),
    (ROOT / "tests/rrhh_transiciones_cases.sql").read_text(),
    source(336),
    (ROOT / "tests/rrhh_compatibilidad_cases.sql").read_text(),
    source(337),
    (ROOT / "tests/rrhh_reclasificacion_cases.sql").read_text(),
    source(338),
    (ROOT / "tests/rrhh_historial_cases.sql").read_text(),
    (ROOT / "tests/fixtures/rrhh_tasas_adapters.sql").read_text(),
    source(339),
    (ROOT / "tests/rrhh_tasas_cases.sql").read_text(),
    source(340),
    (ROOT / "tests/rrhh_anulacion_comercial_cases.sql").read_text(),
    source(341),
    (ROOT / "tests/rrhh_asistencia_automatica_cases.sql").read_text(),
    source(342),
    (ROOT / "tests/rrhh_tardanzas_cases.sql").read_text(),
]
subprocess.run(["psql", "-X", "-v", "ON_ERROR_STOP=1"], input="\n".join(parts), text=True, check=True)
