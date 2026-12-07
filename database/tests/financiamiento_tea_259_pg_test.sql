BEGIN;
DO $$ DECLARE b jsonb; n jsonb; p record; r jsonb; id_nuevo bigint; BEGIN
 b:='{"montoSeparacion":500,"modoInicial":"MINIMA","inicialMinima":5000,"inicialMaxima":null,"inicialFija":null,"cuotasMin":1,"cuotasMax":36,"diasVencimientoSeparacion":7,"sistemaAmortizacion":"FRANCES","moneda":"PEN","motivoPublicacion":"Prueba controlada TEA"}'::jsonb;
 n:=public.fn_fin_normalizar_borrador_v1(b||'{"tasaEfectivaAnualPct":10}'::jsonb);
 IF abs((n->>'tasaNominalAnualPct')::numeric/12-0.7974140429)>0.000000001 THEN RAISE EXCEPTION 'Conversión TEA incorrecta %',n; END IF;
 IF (public.fn_fin_normalizar_borrador_v1(b||'{"tasaNominalAnualPct":10}'::jsonb)->>'tasaNominalAnualPct')::numeric<>10 THEN RAISE EXCEPTION 'Regresión TNA'; END IF;
 BEGIN PERFORM public.fn_fin_normalizar_borrador_v1(b||'{"tasaEfectivaAnualPct":10,"tasaNominalAnualPct":10}'::jsonb); RAISE EXCEPTION 'Doble tasa aceptada'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'BORRADOR_INVALIDO|%' THEN RAISE; END IF; END;
 SELECT * INTO p FROM public.cfg_fin_politicas_versiones ORDER BY id_politica LIMIT 1;
 r:=public.fn_fin_simular_frances_politica_v1(30000,0,5000,12,p.id_politica,NULL);
 IF (r->>'cuotaMensual')::numeric<>2197.90 THEN RAISE EXCEPTION 'Cronograma legacy distinto %',r; END IF;
 -- Inserción de política no publicada dentro de rollback.
 INSERT INTO public.cfg_fin_politicas_versiones(codigo,version,monto_separacion,modo_inicial,inicial_minima,tasa_nominal_anual_pct,tasa_efectiva_anual_pct,cuotas_min,cuotas_max,dias_vencimiento_separacion,sistema_amortizacion,moneda,vigente_desde,id_usuario_publicador,motivo_publicacion,modo_aplicacion)
 VALUES('TEST-TEA-259',1,500,'MINIMA',5000,(n->>'tasaNominalAnualPct')::numeric,10,1,36,7,'FRANCES','PEN',now(),p.id_usuario_publicador,'Prueba transaccional TEA','PROPIA') RETURNING id_politica INTO id_nuevo;
 r:=public.fn_fin_simular_frances_politica_v1(30000,0,5000,12,id_nuevo,NULL);
 IF (r->>'cuotaMensual')::numeric<>2192.89 OR (r->>'tasaEfectivaAnualPct')::numeric<>10 OR (r->'cuotas'->11->>'saldo')::numeric<>0 THEN RAISE EXCEPTION 'Cronograma TEA incorrecto %',r; END IF;
END $$;
ROLLBACK;
