DO $$
DECLARE d date:=(now() AT TIME ZONE 'America/Lima')::date; m integer[]:=ARRAY[240,240,240,240,240,0,0]; e integer[]:=ARRAY[480,480,480,480,480,-1,-1]; s integer[]:=ARRAY[720,720,720,720,720,-1,-1]; p integer[]:=ARRAY[0,0,0,0,0,0,0]; r jsonb;
BEGIN
 r:=public.sp_asesores_jornada_global_v1(1,ARRAY[1,2,3]::bigint[],d,m,e,s,p,30,'Configuración general inicial');
 IF (r->>'cantidad')::int<>3 OR (SELECT count(*) FROM sgi_asesores_privado.jornadas WHERE origen='GLOBAL')<>3 THEN RAISE EXCEPTION 'Asignación global incorrecta'; END IF;
 PERFORM public.sp_asesores_jornada_v2(1,2,d,m,ARRAY[540,540,540,540,540,-1,-1],ARRAY[780,780,780,780,780,-1,-1],p,30,'Excepción individual autorizada');
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas WHERE id_asesor=2 AND origen='INDIVIDUAL' AND entradas[1]=540) OR (SELECT count(*) FROM sgi_asesores_privado.jornadas_revisiones)<>1 THEN RAISE EXCEPTION 'Excepción sin historial'; END IF;
 BEGIN
  PERFORM public.sp_asesores_jornada_global_v1(1,ARRAY[1,2]::bigint[],d+1,m,e,s,p,30,'Intento de sobrescribir excepción');
  RAISE EXCEPTION 'FALLO_TEST';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM='FALLO_TEST' OR SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas WHERE desde=d+1) THEN RAISE EXCEPTION 'Lote no atómico'; END IF;
 INSERT INTO sgi_asesores_privado.marcaciones_asistencia VALUES(3,d);
 BEGIN
  PERFORM public.sp_asesores_jornada_global_v1(1,ARRAY[1,3]::bigint[],d,m,e,s,p,30,'Cambio bloqueado por marcación');
  RAISE EXCEPTION 'FALLO_TEST';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM='FALLO_TEST' OR SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 IF (SELECT count(*) FROM sgi_asesores_privado.jornadas_revisiones)<>1 THEN RAISE EXCEPTION 'Auditoría parcial'; END IF;
 BEGIN
  PERFORM public.sp_asesores_jornada_global_v1(1,ARRAY[4]::bigint[],d,m,e,s,p,30,'Intento con asesor externo');
  RAISE EXCEPTION 'FALLO_TEST';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM='FALLO_TEST' OR SQLERRM NOT LIKE 'ASESOR_INVALIDO|%' THEN RAISE; END IF; END;
 PERFORM public.sp_asesores_jornada_global_v1(1,ARRAY[1,5]::bigint[],d+1,m,e,s,p,30,'Nueva jornada general autorizada');
 IF (SELECT count(*) FROM sgi_asesores_privado.jornadas WHERE desde=d+1 AND origen='GLOBAL')<>2 THEN RAISE EXCEPTION 'Actualización global incorrecta'; END IF;
END $$;
