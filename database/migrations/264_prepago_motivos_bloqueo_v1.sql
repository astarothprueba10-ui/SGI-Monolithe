-- 264: motivos de elegibilidad sin alterar pagos ni activar la política global.
BEGIN;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_portal_prepago_flujo_estado_v1(p_actor bigint, p_venta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE items jsonb; metodos jsonb; motivos jsonb:='[]'::jsonb; plan record; hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_venta_propia_v1(p_actor,p_venta);
 SELECT coalesce(jsonb_agg(t.item ORDER BY t.creado_en DESC,t.id_solicitud),'[]'::jsonb) INTO items FROM (
 SELECT a.id_solicitud,a.creado_en,sgi_finanzas_privado.fn_prepago_cotizacion_json_v1(a)||
 jsonb_build_object('evidencia',CASE WHEN e.id_carga IS NULL THEN NULL ELSE
 sgi_finanzas_privado.fn_prepago_evidencia_json_v1(e)||jsonb_build_object('idMetodoPago',e.id_metodo_pago,'nombreArchivo',e.nombre_archivo,'numeroOperacion',e.numero_declarado,'expiraEn',e.expira_en) END,
 'aplicada',x.id_solicitud IS NOT NULL AND r.id_solicitud IS NULL,'rectificada',r.id_solicitud IS NOT NULL) item
 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a
 LEFT JOIN LATERAL (SELECT z.id_carga FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 z WHERE z.id_solicitud=a.id_solicitud ORDER BY z.numero_version DESC LIMIT 1) ult ON true
 LEFT JOIN sgi_finanzas_privado.pag_evidencias_prepago_v1 e ON e.id_carga=ult.id_carga
 LEFT JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x ON x.id_solicitud=a.id_solicitud
 LEFT JOIN sgi_finanzas_privado.pag_rectificaciones_prepago_v1 r ON r.id_solicitud=a.id_solicitud
 WHERE a.id_actor=p_actor AND a.id_venta=p_venta ORDER BY a.creado_en DESC,a.id_solicitud LIMIT 20
 ) t;
 SELECT coalesce(jsonb_agg(jsonb_build_object('idMetodoPago',m.id_metodo_pago,'nombre',m.nombre,'codigo',m.codigo) ORDER BY m.orden,m.id_metodo_pago),'[]'::jsonb)
 INTO metodos FROM public.cfg_metodos_pago m WHERE m.activo AND m.requiere_voucher AND m.requiere_numero_operacion
 AND m.codigo IN ('TRANSFERENCIA','DEPOSITO','YAPE_PLIN');
 SELECT pp.id_plan_pago,pp.politica_financiera_snapshot INTO plan FROM public.pag_planes_pago pp JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago) WHERE pp.id_venta=p_venta AND pp.es_vigente AND ep.codigo='ACTIVO';
 IF NOT FOUND THEN
  motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','SIN_PLAN_ACTIVO','mensaje','No hay un financiamiento activo para esta operación.'));
 ELSE
  IF EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago e USING(id_estado_pago) WHERE p.id_venta=p_venta AND p.id_plan_pago IS NOT NULL AND e.codigo='REGISTRADO') THEN
   motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','PAGOS_EN_REVISION','mensaje','Hay pagos pendientes de revisión. Espera su validación antes de continuar.'));
  END IF;
  IF plan.politica_financiera_snapshot IS NULL AND sgi_finanzas_privado.fn_prepago_snapshot_historico_v1(plan.id_plan_pago) IS NULL THEN
   motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','CONTRATO_NO_VERIFICADO','mensaje','Las condiciones originales de tu financiamiento requieren verificación interna.'));
  END IF;
  IF EXISTS(SELECT 1 FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota) WHERE c.id_plan_pago=plan.id_plan_pago AND ec.codigo NOT IN ('ANULADA','SUSTITUIDA') AND c.fecha_vencimiento>hoy AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)=0) THEN
   motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','ANTICIPOS_POR_CONCILIAR','mensaje','Existen cuotas adelantadas ya pagadas. Debemos verificar sus intereses antes de calcular un pago definitivo.'));
  END IF;
  IF EXISTS(SELECT 1 FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota) WHERE c.id_plan_pago=plan.id_plan_pago AND ec.codigo NOT IN ('ANULADA','SUSTITUIDA') AND c.fecha_vencimiento<=hoy AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)>0) THEN
   motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','CUOTAS_EXIGIBLES','mensaje','Existen cuotas exigibles pendientes que deben conciliarse antes de continuar.'));
  END IF;
 END IF;
 IF NOT sgi_finanzas_privado.fn_prepago_flujo_habilitado_v1() THEN
  motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','POLITICA_NO_ACTIVA','mensaje','La política de pagos extraordinarios aún no está activa.'));
 END IF;
 RETURN jsonb_build_object('habilitado',sgi_finanzas_privado.fn_prepago_flujo_habilitado_v1(),'motivoBloqueo',motivos->0->>'mensaje','motivosBloqueo',motivos,'items',items,'metodos',metodos);
END $function$;
COMMIT;
