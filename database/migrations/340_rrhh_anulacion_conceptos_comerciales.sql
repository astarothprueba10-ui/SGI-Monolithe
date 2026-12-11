-- Corrige exclusivamente el UPDATE de conceptos comerciales afectado por 332.
-- No cambia datos existentes ni la firma, permisos o reglas de aprobación.
BEGIN;
DO $patch$
DECLARE
 d text;
 anterior constant text := 'UPDATE sgi_asesores_privado.liquidacion_conceptos SET activo=false WHERE id_liquidacion=p_id AND id_asesor IS NOT NULL;';
 correcto constant text := 'UPDATE sgi_asesores_privado.liquidacion_conceptos SET activo=false WHERE id_liquidacion=p_id;';
BEGIN
 d:=pg_get_functiondef('public.sp_asesores_liquidacion_decidir_v1(bigint,bigint,text,text,text)'::regprocedure);
 IF strpos(d,anterior)=0 THEN
  IF strpos(d,correcto)>0 THEN RETURN; END IF;
  RAISE EXCEPTION 'RRHH_LIQ_CONCEPTOS_ANCLA';
 END IF;
 IF strpos(substring(d from strpos(d,anterior)+length(anterior)),anterior)>0 THEN
  RAISE EXCEPTION 'RRHH_LIQ_CONCEPTOS_ANCLA_DUPLICADA';
 END IF;
 EXECUTE replace(d,anterior,correcto);
END $patch$;
COMMIT;
