-- 301: Calculador puro de retenciones por desistimiento (preparación).
-- No cambia el flujo operativo, no modifica registros, no activa tarifas.
BEGIN;
CREATE FUNCTION sgi_asesores_privado.calcular_retencion_desistimiento_v1(
 p_abonado numeric,p_comision_confirmada numeric,p_tasa_administrativa numeric,p_procede boolean
) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE c numeric; g numeric; cr numeric; gr numeric;
BEGIN
 IF p_procede IS NULL OR p_abonado IS NULL OR p_comision_confirmada IS NULL
 OR p_abonado NOT BETWEEN 0 AND 99999999999999.99 OR p_comision_confirmada NOT BETWEEN 0 AND 99999999999999.99
 OR p_abonado<>round(p_abonado,2) OR p_comision_confirmada<>round(p_comision_confirmada,2)
 OR (p_tasa_administrativa IS NOT NULL AND (p_tasa_administrativa NOT BETWEEN 0 AND 100 OR p_tasa_administrativa<>round(p_tasa_administrativa,4)))
 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Importes, tasa o procedencia inválidos.'; END IF;
 IF NOT p_procede THEN
   RETURN jsonb_build_object('estado','NO_PROCEDE_POLITICA','abonado',p_abonado,'comisionPagada',p_comision_confirmada,'tasaAdministrativa',NULL,'comisionRetenida',0,'administrativosRetenidos',0,'retencionTotal',0,'devolucionPropuesta',p_abonado,'limitada',false);
 END IF;
 IF p_tasa_administrativa IS NULL THEN
   RETURN jsonb_build_object('estado','TASA_PENDIENTE','abonado',p_abonado,'comisionPagada',p_comision_confirmada,'tasaAdministrativa',NULL,'retencionTotal',NULL,'devolucionPropuesta',NULL);
 END IF;
 c:=p_comision_confirmada;
 g:=round(p_abonado*p_tasa_administrativa/100,2);
 -- Prioridad propuesta: comisión confirmada, después gastos administrativos.
 cr:=least(c,p_abonado); gr:=least(g,p_abonado-cr);
 RETURN jsonb_build_object('estado','CALCULADA','abonado',p_abonado,'comisionPagada',c,
   'tasaAdministrativa',p_tasa_administrativa,'administrativosCalculados',g,
   'comisionRetenida',cr,'administrativosRetenidos',gr,
   'retencionTotal',cr+gr,'devolucionPropuesta',p_abonado-cr-gr,
   'limitada',c+g>p_abonado,'comisionNoCubierta',c-cr,'administrativosNoCubiertos',g-gr);
END $$;
REVOKE ALL ON FUNCTION sgi_asesores_privado.calcular_retencion_desistimiento_v1(numeric,numeric,numeric,boolean) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
COMMIT;
