-- 230: cotizacion y conformidad condicionadas a politica contractual aprobada.
-- No activa la politica, no permite cargar vouchers ni aplicar dinero.
BEGIN;
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_politica_habilitada_v1()
RETURNS sgi_finanzas_privado.pag_politicas_prepago_v1
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog,sgi_finanzas_privado AS $$
DECLARE p sgi_finanzas_privado.pag_politicas_prepago_v1%ROWTYPE;
BEGIN
 SELECT codigo,estado,reglas,referencia_aprobacion,aprobado_por,aprobado_en,creado_en
 INTO p FROM sgi_finanzas_privado.pag_politicas_prepago_v1
 WHERE estado='APROBADA' AND reglas->>'devengo'='PRORRATA_DIAS_PERIODO_V1'
 AND reglas->>'fechaEfectiva'='FECHA_ABONO_BANCARIO_VERIFICADA'
 AND reglas->>'redondeo'='HALF_UP_2_AJUSTE_ULTIMA_CUOTA'
 AND reglas->>'alcanceCotizacion'='PLAN_CONCILIADO_SIN_MORA_V1'
 AND reglas->>'activacion'='COTIZACION_CONFORMIDAD_V1'
 AND reglas->'penalidadPrepago'='0'::jsonb
 ORDER BY codigo LIMIT 1;
 IF NOT FOUND OR (SELECT count(*) FROM sgi_finanzas_privado.pag_politicas_prepago_v1 WHERE estado='APROBADA')<>1
 THEN RAISE EXCEPTION 'PREPAGO_POLITICA_NO_APROBADA|Solicite atencion financiera; no existe una politica habilitada.'; END IF;
 RETURN p;
END;
$$;

CREATE FUNCTION sgi_finanzas_privado.fn_prepago_cotizacion_json_v1(
 a sgi_finanzas_privado.pag_solicitudes_prepago_v1)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('idSolicitud',a.id_solicitud,'idVenta',a.id_venta,'idPlan',a.id_plan_origen,
 'estado',a.estado,'modalidad',a.modalidad,'fechaCorte',a.fecha_corte,'validaHastaFecha',a.fecha_corte,
 'montoCotizado',a.monto_declarado,'capitalExtraordinario',a.capital_extraordinario,
 'interesDevengado',a.interes_devengado,'simulacion',a.simulacion,'conformidadEn',a.conformidad_en,
 'vigenteHoy',a.fecha_corte=(now() AT TIME ZONE 'America/Lima')::date,
 'pagoHabilitado',false,'advertencia','Conformidad sobre una cotizacion; no es autorizacion de deposito ni confirmacion de pago.')
$$;

CREATE FUNCTION sgi_finanzas_privado.sp_portal_prepago_cotizar_v1(
 p_actor bigint,p_solicitud uuid,p_venta bigint,p_modalidad text,p_abono numeric)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE p sgi_finanzas_privado.pag_politicas_prepago_v1%ROWTYPE;
 a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
 b jsonb; v_plan bigint; v_moneda integer; v_abono numeric;
BEGIN
 IF p_solicitud IS NULL OR p_venta IS NULL OR p_venta<=0
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Solicitud invalida.'; END IF;
 -- Autorizacion inicial antes de bloquear filas de una venta.
 b:=sgi_finanzas_privado.sp_portal_prepago_proyeccion_fecha_v1(p_actor,p_venta,p_modalidad,p_abono);
 p:=sgi_finanzas_privado.fn_prepago_politica_habilitada_v1();
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=p_venta FOR UPDATE;
 SELECT pp.id_plan_pago,pp.id_moneda INTO v_plan,v_moneda FROM public.pag_planes_pago pp
 WHERE pp.id_venta=p_venta AND pp.es_vigente FOR UPDATE;
 b:=sgi_finanzas_privado.sp_portal_prepago_proyeccion_fecha_v1(p_actor,p_venta,p_modalidad,p_abono);
 IF v_plan IS DISTINCT FROM (b->>'idPlan')::bigint THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|El plan cambio.'; END IF;
 p:=sgi_finanzas_privado.fn_prepago_politica_habilitada_v1();
 v_abono:=(b->>'capitalExtraordinario')::numeric;
 b:=(b-'advertencia'-'politica')||jsonb_build_object('codigoPolitica',p.codigo,'pagoHabilitado',false);
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=p_solicitud;
 IF FOUND THEN
   IF a.id_actor<>p_actor OR a.id_venta<>p_venta OR a.modalidad<>p_modalidad
      OR a.capital_extraordinario<>v_abono OR a.simulacion IS DISTINCT FROM b
      OR a.politica_snapshot IS DISTINCT FROM p.reglas
      OR a.estado NOT IN ('SIMULADA','CONFORME')
   THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Cotizacion desactualizada o identificador no disponible.'; END IF;
   RETURN sgi_finanzas_privado.fn_prepago_cotizacion_json_v1(a);
 END IF;
 INSERT INTO sgi_finanzas_privado.pag_solicitudes_prepago_v1
 (id_solicitud,id_venta,id_plan_origen,id_moneda,id_actor,codigo_politica,politica_snapshot,
 modalidad,fecha_corte,monto_declarado,capital_antes,capital_extraordinario,monto_obligaciones_previas,interes_devengado,simulacion)
 VALUES(p_solicitud,p_venta,v_plan,v_moneda,p_actor,p.codigo,p.reglas,p_modalidad,(b->>'fechaCorte')::date,
 (b->>'montoReferencialDeposito')::numeric,(b->>'capitalAntes')::numeric,v_abono,0,
 (b->>'interesDevengado')::numeric,b) RETURNING * INTO a;
 INSERT INTO sgi_finanzas_privado.pag_eventos_prepago_v1(id_evento,id_solicitud,id_actor,tipo,detalle)
 VALUES(gen_random_uuid(),p_solicitud,p_actor,'SIMULACION',jsonb_build_object('fechaCorte',a.fecha_corte,'monto',a.monto_declarado));
 RETURN sgi_finanzas_privado.fn_prepago_cotizacion_json_v1(a);
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Identificador no disponible.';
END;
$$;

CREATE FUNCTION sgi_finanzas_privado.sp_portal_prepago_conformar_v1(
 p_actor bigint,p_solicitud uuid,p_monto numeric)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE p sgi_finanzas_privado.pag_politicas_prepago_v1%ROWTYPE;
 a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE; b jsonb; v_plan bigint;
BEGIN
 PERFORM public.sp_portal_cliente_resumen_v1(p_actor);
 IF p_solicitud IS NULL OR p_monto IS NULL OR p_monto<=0 OR p_monto<>round(p_monto,2)
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Conformidad invalida.'; END IF;
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1
 WHERE id_solicitud=p_solicitud AND id_actor=p_actor;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Cotizacion no disponible.'; END IF;
 -- Siempre venta, plan y solicitud en el mismo orden.
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE;
 SELECT pp.id_plan_pago INTO v_plan FROM public.pag_planes_pago pp WHERE pp.id_venta=a.id_venta AND pp.es_vigente FOR UPDATE;
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=p_solicitud AND id_actor=p_actor FOR UPDATE;
 IF NOT FOUND OR a.fecha_corte<>(now() AT TIME ZONE 'America/Lima')::date
 OR a.estado NOT IN ('SIMULADA','CONFORME') OR a.monto_declarado<>p_monto OR v_plan IS DISTINCT FROM a.id_plan_origen
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Cotizacion vencida o condiciones distintas.'; END IF;
 b:=sgi_finanzas_privado.sp_portal_prepago_proyeccion_fecha_v1(p_actor,a.id_venta,a.modalidad,
 CASE WHEN a.modalidad='LIQUIDACION_TOTAL' THEN NULL ELSE a.capital_extraordinario END);
 p:=sgi_finanzas_privado.fn_prepago_politica_habilitada_v1();
 b:=(b-'advertencia'-'politica')||jsonb_build_object('codigoPolitica',p.codigo,'pagoHabilitado',false);
 IF b IS DISTINCT FROM a.simulacion OR p.codigo<>a.codigo_politica OR p.reglas IS DISTINCT FROM a.politica_snapshot
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Solicite una nueva cotizacion.'; END IF;
 IF a.estado='CONFORME' THEN RETURN sgi_finanzas_privado.fn_prepago_cotizacion_json_v1(a); END IF;
 UPDATE sgi_finanzas_privado.pag_solicitudes_prepago_v1 SET estado='CONFORME',conformidad_en=now(),actualizado_en=now()
 WHERE id_solicitud=p_solicitud RETURNING * INTO a;
 INSERT INTO sgi_finanzas_privado.pag_eventos_prepago_v1(id_evento,id_solicitud,id_actor,tipo,detalle)
 VALUES(gen_random_uuid(),p_solicitud,p_actor,'CONFORMIDAD',jsonb_build_object('fechaCorte',a.fecha_corte,'monto',p_monto));
 RETURN sgi_finanzas_privado.fn_prepago_cotizacion_json_v1(a);
END;
$$;

REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_politica_habilitada_v1(),
 sgi_finanzas_privado.fn_prepago_cotizacion_json_v1(sgi_finanzas_privado.pag_solicitudes_prepago_v1),
 sgi_finanzas_privado.sp_portal_prepago_cotizar_v1(bigint,uuid,bigint,text,numeric),
 sgi_finanzas_privado.sp_portal_prepago_conformar_v1(bigint,uuid,numeric)
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
-- No GRANT a los roles backend: se mantiene inaccesible hasta aprobar politica,
-- probar caso positivo y habilitar endpoints en una migracion posterior.
COMMIT;
