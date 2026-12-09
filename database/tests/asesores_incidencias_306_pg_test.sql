\set ON_ERROR_STOP on
BEGIN;
DO $test$
DECLARE x jsonb;y jsonb;v integer;j bigint;f date;q date;m text:='Sustento de evaluación laboral sintética';hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 IF current_database()<>'monolithe_asesores_ci' THEN RAISE EXCEPTION 'Solo base desechable'; END IF;
 q:=(date_trunc('month',hoy::timestamp)-interval '1 month')::date;
 f:=q+((8-extract(isodow FROM q)::integer)%7);
 x:=sgi_asesores_privado.preliquidar(10,q);
 IF x ? 'revisionLaboral' THEN RAISE EXCEPTION 'Sin política se alteró quincena histórica';END IF;
 BEGIN PERFORM public.sp_asesores_incidencia_politica_v1(2,hoy+1,10,5,m);RAISE EXCEPTION 'RRHH pudo configurar política';EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO|%' THEN RAISE; END IF;END;
 BEGIN PERFORM public.sp_asesores_incidencia_politica_v1(1,hoy,10,5,m);RAISE EXCEPTION 'Vigencia retroactiva admitida';EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO|%' THEN RAISE; END IF;END;
 PERFORM public.sp_asesores_incidencia_politica_v1(1,hoy+1,10,5,m);
 -- Fecha histórica simulada para validar la vigencia sin cambiar el reloj.
 INSERT INTO sgi_asesores_privado.politicas_incidencias(desde,tolerancia,plazo,motivo,actor) VALUES(q,10,5,m,1);
 INSERT INTO sgi_asesores_privado.jornadas(id_asesor,id_condicion,desde,minutos,entradas,salidas,pausas,divisor_dias)
 VALUES(10,1,q,ARRAY[480,0,0,0,0,0,0],ARRAY[480,-1,-1,-1,-1,-1,-1],ARRAY[1020,-1,-1,-1,-1,-1,-1],ARRAY[60,0,0,0,0,0,0],30) RETURNING id_jornada INTO j;
 INSERT INTO sgi_asesores_privado.marcaciones_asistencia(id_asesor,fecha,tipo,hora,id_jornada,id_condicion) VALUES
 (10,f,'ENTRADA',(f::timestamp+interval '8 hours 12 minutes') AT TIME ZONE 'America/Lima',j,1),
 (10,f,'SALIDA',(f::timestamp+interval '16 hours 50 minutes') AT TIME ZONE 'America/Lima',j,1);
 x:=sgi_asesores_privado.incidencia_estado(10,f);
 IF x->'datos'->'alertas' IS DISTINCT FROM '["TARDANZA","SALIDA_ANTICIPADA"]'::jsonb OR (x->'datos'->>'tardanza')::int<>12 OR (x->'datos'->>'anticipada')::int<>10 THEN RAISE EXCEPTION 'Detección incorrecta: %',x;END IF;
 IF sgi_asesores_privado.incidencia_estado(10,f+1) IS NOT NULL THEN RAISE EXCEPTION 'Descanso genera incidencia';END IF;
 x:=sgi_asesores_privado.preliquidar(10,q);
 IF (x->>'listo')::boolean OR NOT (x->'incidencias' ? 'INCIDENCIAS_LABORALES_POR_EVALUAR:2') THEN RAISE EXCEPTION 'No bloquea quincena pendiente: %',x;END IF;
 BEGIN PERFORM public.sp_asesores_incidencia_decidir_v1(2,10,f,0,'FALTA_INJUSTIFICADA',m);RAISE EXCEPTION 'Tardanza generó falta completa';EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE;END IF;END;
 PERFORM public.sp_asesores_incidencia_decidir_v1(2,10,f,0,'SIN_AJUSTE',m);
 IF sgi_asesores_privado.incidencia_estado(10,f)->>'estado'<>'RESUELTA' THEN RAISE EXCEPTION 'No resolvió tardanza';END IF;
 BEGIN PERFORM public.sp_asesores_incidencia_solicitar_v1(4,20,f+7,'PERMISO',m,true);RAISE EXCEPTION 'Plazo vencido admitido';EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE;END IF;END;
 PERFORM public.sp_asesores_incidencia_solicitar_v1(2,10,f+7,'INASISTENCIA',m,false);
 BEGIN PERFORM public.sp_asesores_incidencia_decidir_v1(2,10,f+7,0,'FALTA_INJUSTIFICADA',m);RAISE EXCEPTION 'Versión obsoleta admitida';EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE;END IF;END;
 PERFORM public.sp_asesores_incidencia_decidir_v1(2,10,f+7,1,'FALTA_INJUSTIFICADA',m);
 x:=sgi_asesores_privado.preliquidar(10,q);
 IF NOT (x->>'listo')::boolean OR (x->>'descuentos')::numeric IS DISTINCT FROM 43.33 OR (SELECT count(*) FROM jsonb_array_elements(x->'items') z WHERE z->>'tipo'='DESCUENTO')<>1 THEN RAISE EXCEPTION 'Descuento duplicado o quincena bloqueada: %',x;END IF;
 IF (SELECT count(*) FROM sgi_asesores_privado.incidencias_eventos)<>3 THEN RAISE EXCEPTION 'Trazabilidad incompleta';END IF;
 UPDATE sgi_asesores_privado.marcaciones_asistencia SET hora=hora+interval '1 minute' WHERE id_asesor=10 AND fecha=f AND tipo='ENTRADA';
 y:=sgi_asesores_privado.preliquidar(10,q);
 IF (y->>'listo')::boolean OR x->>'huella'=y->>'huella' THEN RAISE EXCEPTION 'No detectó modificación de evidencia';END IF;
 IF sgi_asesores_privado.incidencia_estado(10,f)->>'estado'<>'DESACTUALIZADA' THEN RAISE EXCEPTION 'Evidencia obsoleta no marcada';END IF;
 PERFORM public.sp_asesores_incidencia_decidir_v1(2,10,f,1,'SIN_AJUSTE',m);
 INSERT INTO sgi_asesores_privado.liquidaciones(id_asesor,periodo,hasta,estado) VALUES(10,q,q+14,'PAGADA');
 BEGIN PERFORM public.sp_asesores_incidencia_solicitar_v1(2,10,f,'RECTIFICACION',m,false);RAISE EXCEPTION 'Periodo pagado editable';EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE;END IF;END;
 x:=public.sp_asesores_incidencias_listar_v1(4,q,q+14,true);
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(x->'asesores') a WHERE (a->>'id')::bigint<>10) OR EXISTS(SELECT 1 FROM jsonb_array_elements(x->'items') a WHERE (a->>'idAsesor')::bigint<>10) THEN RAISE EXCEPTION 'Fuga de expediente';END IF;
 IF has_function_privilege('authenticated','public.sp_asesores_incidencia_decidir_v1(bigint,bigint,date,integer,text,text)','EXECUTE') THEN RAISE EXCEPTION 'RPC expuesto';END IF;
 RAISE NOTICE 'OK: políticas, detección, evaluación, descuento único, huella, periodo cerrado y alcance.';
END $test$;
ROLLBACK;
