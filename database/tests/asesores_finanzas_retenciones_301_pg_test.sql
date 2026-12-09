\set ON_ERROR_STOP on
BEGIN;
DO $test$
DECLARE x jsonb;
BEGIN
 IF current_database()<>'monolithe_asesores_ci' THEN RAISE EXCEPTION 'Solo base desechable'; END IF;
 x:=sgi_asesores_privado.calcular_retencion_desistimiento_v1(10000,2000,10,true);
 IF (x->>'devolucionPropuesta')::numeric IS DISTINCT FROM 7000 OR (x->>'retencionTotal')::numeric IS DISTINCT FROM 3000 OR (x->>'administrativosRetenidos')::numeric IS DISTINCT FROM 1000 THEN RAISE EXCEPTION 'Caso ordinario incorrecto: %',x; END IF;
 x:=sgi_asesores_privado.calcular_retencion_desistimiento_v1(2500,2400,10,true);
 IF (x->>'retencionTotal')::numeric IS DISTINCT FROM 2500 OR (x->>'devolucionPropuesta')::numeric IS DISTINCT FROM 0 OR (x->>'administrativosRetenidos')::numeric IS DISTINCT FROM 100 OR (x->>'administrativosNoCubiertos')::numeric IS DISTINCT FROM 150 OR (x->>'limitada')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'Límite incorrecto: %',x; END IF;
 x:=sgi_asesores_privado.calcular_retencion_desistimiento_v1(500,2000,5,true);
 IF (x->>'comisionRetenida')::numeric IS DISTINCT FROM 500 OR (x->>'comisionNoCubierta')::numeric IS DISTINCT FROM 1500 OR (x->>'administrativosRetenidos')::numeric IS DISTINCT FROM 0 OR (x->>'devolucionPropuesta')::numeric IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'Comisión superior al abono: %',x; END IF;
 x:=sgi_asesores_privado.calcular_retencion_desistimiento_v1(10000,0,10,true);
 IF (x->>'retencionTotal')::numeric IS DISTINCT FROM 1000 OR (x->>'devolucionPropuesta')::numeric IS DISTINCT FROM 9000 THEN RAISE EXCEPTION 'Sin comisión pagada: %',x; END IF;
 x:=sgi_asesores_privado.calcular_retencion_desistimiento_v1(10000,2000,NULL,true);
 IF x->>'estado' IS DISTINCT FROM 'TASA_PENDIENTE' OR x->>'retencionTotal' IS NOT NULL OR x->>'devolucionPropuesta' IS NOT NULL THEN RAISE EXCEPTION 'Tasa pendiente no bloquea cálculo: %',x; END IF;
 x:=sgi_asesores_privado.calcular_retencion_desistimiento_v1(10000,2000,NULL,false);
 IF x->>'estado' IS DISTINCT FROM 'NO_PROCEDE_POLITICA' OR (x->>'devolucionPropuesta')::numeric IS DISTINCT FROM 10000 THEN RAISE EXCEPTION 'Retención no procedente: %',x; END IF;
 x:=sgi_asesores_privado.calcular_retencion_desistimiento_v1(333.33,0,7.5,true);
 IF (x->>'retencionTotal')::numeric IS DISTINCT FROM 25 OR (x->>'devolucionPropuesta')::numeric IS DISTINCT FROM 308.33 THEN RAISE EXCEPTION 'Redondeo incorrecto: %',x; END IF;
 x:=sgi_asesores_privado.calcular_retencion_desistimiento_v1(0,500,10,true);
 IF (x->>'retencionTotal')::numeric IS DISTINCT FROM 0 OR (x->>'devolucionPropuesta')::numeric IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'Sin abono: %',x; END IF;
 BEGIN PERFORM sgi_asesores_privado.calcular_retencion_desistimiento_v1(100,0,101,true); RAISE EXCEPTION 'Tasa inválida admitida'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM sgi_asesores_privado.calcular_retencion_desistimiento_v1(-100,0,10,true); RAISE EXCEPTION 'Abono negativo admitido'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM sgi_asesores_privado.calcular_retencion_desistimiento_v1(100,0,10,NULL); RAISE EXCEPTION 'Procedencia no evaluada admitida'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO|%' THEN RAISE; END IF; END;
 IF has_function_privilege('authenticated','sgi_asesores_privado.calcular_retencion_desistimiento_v1(numeric,numeric,numeric,boolean)','EXECUTE') THEN RAISE EXCEPTION 'Calculador privado expuesto'; END IF;
 RAISE NOTICE 'OK: retención por desistimiento, límite del abono, tasa pendiente y redondeo.';
END $test$;
ROLLBACK;
