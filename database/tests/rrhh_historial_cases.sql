DO $$
DECLARE d date:=rrhh_contratos_privado.hoy(); r jsonb; w bigint;
BEGIN
 SELECT id_trabajador INTO w FROM public.rrhh_trabajadores WHERE id_persona=2;
 r:=public.sp_rrhh_asistencia_listar_v1(1,d,d);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'marcaciones') m WHERE (m->>'idTrabajador')::bigint=w AND m->>'tipo'='ENTRADA' AND m->>'idJornada' IS NOT NULL AND m->>'idCondicion' IS NOT NULL) THEN RAISE EXCEPTION 'FAIL: historial sin entrada trazable'; END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'registros') a WHERE (a->>'idTrabajador')::bigint=w AND a->'validacionQr'->>'entrada' IS NOT NULL AND a->'validacionQr'->>'salida' IS NOT NULL) THEN RAISE EXCEPTION 'FAIL: validación QR no enlazada'; END IF;
 IF has_function_privilege('anon','public.sp_rrhh_asistencia_listar_v1(bigint,date,date)','EXECUTE') THEN RAISE EXCEPTION 'FAIL: acceso anónimo'; END IF;
 RAISE NOTICE 'RRHH historial: marcaciones, jornada, condición y validación oficial enlazadas';
END $$;
