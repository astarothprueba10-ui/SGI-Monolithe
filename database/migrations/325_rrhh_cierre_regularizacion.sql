-- Cierra la transición una vez regularizados todos los expedientes.
-- No modifica contratos históricos, fechas, usuarios ni roles.
BEGIN;
LOCK TABLE public.rrhh_trabajadores IN SHARE ROW EXCLUSIVE MODE;
DO $$
BEGIN
 IF EXISTS(SELECT 1 FROM public.rrhh_trabajadores t WHERE NOT t.requiere_vigencia_contractual OR NOT EXISTS(
   SELECT 1 FROM rrhh_contratos_privado.contratos c WHERE c.id_trabajador=t.id_trabajador))
 THEN RAISE EXCEPTION 'CONTRATO_REGULARIZACION_PENDIENTE'; END IF;
END $$;
-- Se mantiene la columna para compatibilidad con las funciones ya desplegadas,
-- pero ningún expediente podrá volver a usar la excepción transitoria.
ALTER TABLE public.rrhh_trabajadores
 ADD CONSTRAINT ck_rrhh_vigencia_contractual_obligatoria CHECK(requiere_vigencia_contractual IS TRUE);
CREATE OR REPLACE FUNCTION rrhh_contratos_privado.validar(p_modalidad text,p_inicio date,p_fin date,p_motivo text) RETURNS void
 LANGUAGE plpgsql SET search_path=pg_catalog,pg_temp AS $$
 BEGIN
  IF p_modalidad IS NULL OR p_modalidad NOT IN ('DETERMINADO','INDETERMINADO')
   OR p_inicio IS NULL OR NOT isfinite(p_inicio)
   OR (p_modalidad='DETERMINADO' AND (p_fin IS NULL OR NOT isfinite(p_fin) OR p_fin<p_inicio))
   OR (p_modalidad='INDETERMINADO' AND p_fin IS NOT NULL)
   OR length(coalesce(btrim(p_motivo),'')) NOT BETWEEN 1 AND 1000
  THEN RAISE EXCEPTION 'CONTRATO_DATOS_INVALIDOS'; END IF;
  IF p_inicio<rrhh_contratos_privado.hoy() OR (p_fin IS NOT NULL AND p_fin<rrhh_contratos_privado.hoy())
  THEN RAISE EXCEPTION 'CONTRATO_FECHA_PASADA'; END IF;
 END $$;
COMMIT;
