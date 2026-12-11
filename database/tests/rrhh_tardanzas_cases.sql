DO $$
DECLARE v integer; esperado numeric; real numeric; d date:=rrhh_contratos_privado.hoy(); r jsonb;
BEGIN
 FOREACH v IN ARRAY ARRAY[20,30,31,45,60,117] LOOP
  esperado:=round(1500::numeric/30/480*greatest(0,v-30),2);
  real:=sgi_asesores_privado.calcular_descuento_tardanza(1500,30,480,v,30,100);
  IF real IS DISTINCT FROM esperado THEN RAISE EXCEPTION 'FAIL: cálculo tardanza % %',v,real; END IF;
 END LOOP;
 IF sgi_asesores_privado.calcular_descuento_tardanza(1500,30,480,60,30,0)<>0 OR sgi_asesores_privado.calcular_descuento_tardanza(1500,30,480,60,30,50)<>1.56 OR sgi_asesores_privado.calcular_descuento_tardanza(1500,30,480,1000,30,100)<>50 THEN RAISE EXCEPTION 'FAIL: porcentaje o tope'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.politicas_incidencias WHERE descuento_tardanza) THEN RAISE EXCEPTION 'FAIL: retroactividad'; END IF;
 BEGIN PERFORM public.sp_rrhh_politica_tardanza_v1(11,d,30,1,true,100,'Política económica retrospectiva'); RAISE EXCEPTION 'FAIL: vigencia histórica'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO%' THEN RAISE; END IF; END;
 r:=public.sp_rrhh_politica_tardanza_v1(11,d+1,30,1,true,100,'Política económica futura sintética');
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.politicas_incidencias WHERE id=(r->>'id')::bigint AND descuento_tardanza AND porcentaje_tardanza=100) THEN RAISE EXCEPTION 'FAIL: configuración futura'; END IF;
 IF has_function_privilege('anon','public.sp_rrhh_politica_tardanza_v1(bigint,date,integer,integer,boolean,integer,text)','EXECUTE') THEN RAISE EXCEPTION 'FAIL: política pública'; END IF;
 RAISE NOTICE 'RRHH 342: fórmula, tolerancia, porcentaje, límite, vigencia y permisos';
END $$;
