-- 276: lectura privada, notificaciones por subsanacion y estado de revision.
BEGIN;
CREATE OR REPLACE FUNCTION public.sp_crm_avisos_comerciales_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 IF NOT (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.view'::varchar),false) OR (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false))) THEN
 RAISE EXCEPTION 'DENEGADO|Se requiere sales.view.'; END IF;
 RETURN (
 WITH actor AS (
  SELECT u.id_usuario,u.id_persona,a.id_asesor
  FROM public.seg_usuarios u JOIN public.cfg_estados_usuario eu USING(id_estado_usuario)
  LEFT JOIN public.com_asesores a ON a.id_persona=u.id_persona AND a.fecha_inicio<=CURRENT_DATE AND (a.fecha_fin IS NULL OR a.fecha_fin>=CURRENT_DATE)
    AND EXISTS(SELECT 1 FROM public.cfg_estados_asesor ea WHERE ea.id_estado_asesor=a.id_estado_asesor AND ea.activo AND ea.permite_operar)
  WHERE u.id_usuario=p_actor AND eu.codigo='ACTIVO'
 ), cierres AS (
  SELECT s.id_solicitud,s.tipo_operacion,s.id_venta,s.id_reserva,coalesce(z.fecha_cierre,s.fecha_ejecucion) fecha,
    coalesce(v.codigo,r.codigo) operacion,coalesce(v.id_lote,r.id_lote) id_lote,
    coalesce(titular.id_persona,r.id_persona) id_cliente_persona,
    (coalesce(z.liberar_lote,false) OR EXISTS(SELECT 1 FROM public.crm_anulaciones_historial h WHERE h.id_solicitud=s.id_solicitud
      AND h.evento='ANULACION_EJECUTADA' AND h.estados_despues->>'estadoLote'='DISPONIBLE')) libera
  FROM public.crm_solicitudes_anulacion s
  LEFT JOIN public.crm_anulaciones_regularizacion z USING(id_solicitud)
  LEFT JOIN public.ven_ventas v ON v.id_venta=s.id_venta
  LEFT JOIN public.ven_reservas r ON r.id_reserva=coalesce(s.id_reserva,v.id_reserva)
  LEFT JOIN LATERAL (SELECT cl.id_persona FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente)
    WHERE vc.id_venta=v.id_venta AND vc.titular ORDER BY vc.id_venta_cliente LIMIT 1) titular ON true
  WHERE s.estado='EJECUTADA' AND coalesce(z.fecha_cierre,s.fecha_ejecucion)>=now()-interval '30 days'
 ), liberados AS (
  SELECT DISTINCT ON (c.id_lote) c.id_solicitud,c.fecha,l.codigo lote,pr.nombre proyecto
  FROM cierres c JOIN public.inm_lotes l ON l.id_lote=c.id_lote
  JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
  JOIN public.cfg_estados_lote el USING(id_estado_lote)
  WHERE el.codigo='DISPONIBLE' AND l.activo
  AND (SELECT max(h.fecha_cambio) FROM public.inm_lotes_historial_estado h WHERE h.id_lote=l.id_lote AND h.id_estado_nuevo=l.id_estado_lote)=c.fecha
  AND (c.libera OR EXISTS(SELECT 1 FROM public.inm_lotes_historial_estado h WHERE h.id_lote=l.id_lote AND h.fecha_cambio=c.fecha AND h.id_estado_nuevo=l.id_estado_lote AND h.id_estado_anterior IS DISTINCT FROM h.id_estado_nuevo))
  ORDER BY c.id_lote,c.fecha DESC,c.id_solicitud DESC
 ), roles_actor AS (
 SELECT r.codigo FROM public.seg_usuarios_roles ur JOIN public.seg_roles r USING(id_rol)
 WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo
 ), pagos_portal AS (
 SELECT 'pago-cliente:'||v.id_voucher id,p.id_venta,v.fecha_carga fecha,p.monto,
 CASE WHEN i.id_voucher IS NOT NULL THEN 'Pago de inicial recibido' WHEN c.modalidad_portal='ADELANTO' THEN 'Adelanto de cuotas recibido' ELSE 'Pago de cuota recibido' END titulo,
 CASE WHEN i.id_voucher IS NOT NULL THEN '/finanzas?tab=ingresos&subtab=ventas&venta='||p.id_venta||'&codigo='||ve.codigo ELSE '/finanzas?tab=ingresos&subtab=cuotas&voucher='||v.id_voucher||'&codigo='||v.codigo END ruta_finanzas
 FROM public.pag_vouchers v JOIN public.pag_pagos p USING(id_pago) JOIN public.ven_ventas ve USING(id_venta)
 LEFT JOIN LATERAL (SELECT c.id_voucher,c.modalidad_portal,c.id_actor FROM public.pag_cargas_voucher_cuota c WHERE c.id_voucher=v.id_voucher AND c.id_pago=p.id_pago LIMIT 1) c ON true
 LEFT JOIN LATERAL (SELECT i.id_voucher,i.id_actor FROM public.pag_cargas_voucher_inicial_v1 i WHERE i.id_voucher=v.id_voucher AND i.id_pago=p.id_pago LIMIT 1) i ON true
 WHERE v.fecha_carga>=now()-interval '30 days' AND p.id_venta IS NOT NULL
 AND (c.id_voucher IS NOT NULL OR i.id_voucher IS NOT NULL)
 UNION ALL
 SELECT 'prepago-cliente:'||e.id_carga,a.id_venta,e.recibido_en,e.monto_declarado,
 CASE WHEN a.modalidad='LIQUIDACION_TOTAL' THEN 'Liquidación anticipada recibida' ELSE 'Amortización recibida' END,
 '/finanzas?tab=ingresos&subtab=amortizaciones&solicitud='||a.id_solicitud
 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a JOIN sgi_finanzas_privado.pag_evidencias_prepago_v1 e USING(id_solicitud)
 WHERE e.recibido_en>=now()-interval '30 days' AND e.estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA')
 ), avisos AS (
  SELECT p.id,p.titulo,ve.codigo||' · S/ '||to_char(p.monto,'FM999999999990.00')||' · Comprobante registrado por el cliente.',p.fecha,
   CASE WHEN EXISTS(SELECT 1 FROM roles_actor WHERE codigo IN ('FINANZAS','GERENCIA','ADMINISTRADOR'))
        AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) THEN p.ruta_finanzas
        ELSE '/crm?comprador='||tit.codigo END ruta
  FROM pagos_portal p JOIN public.ven_ventas ve ON ve.id_venta=p.id_venta
  LEFT JOIN LATERAL (SELECT cl.codigo FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente)
    WHERE vc.id_venta=p.id_venta AND vc.titular ORDER BY vc.id_venta_cliente LIMIT 1) tit ON true
  WHERE EXISTS(SELECT 1 FROM actor) AND (
    (EXISTS(SELECT 1 FROM roles_actor WHERE codigo IN ('FINANZAS','GERENCIA','ADMINISTRADOR')) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false))
    OR (tit.codigo IS NOT NULL AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'crm.view'::varchar),false)
        AND public.fn_crm_puede_consultar_venta_v1(p_actor,p.id_venta)
        AND (EXISTS(SELECT 1 FROM roles_actor WHERE codigo='SUPERVISOR_COMERCIAL')
          OR (EXISTS(SELECT 1 FROM roles_actor WHERE codigo='ASESOR') AND EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN actor a ON a.id_asesor=va.id_asesor WHERE va.id_venta=p.id_venta AND va.es_principal))))
  )
  UNION
  SELECT 'voucher-subsanado:'||o.id_observacion,'Comprobante subsanado por cliente',ve.codigo||' · '||v.codigo||' · Nueva revisión financiera pendiente.',o.subsanado_en,
  '/finanzas?tab=ingresos&subtab=cuotas&voucher='||v.id_voucher||'&codigo='||sgi_finanzas_privado.fn_codigo_fin_v1('VOU',CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota c WHERE c.id_voucher=v.id_voucher) THEN 'CUO' ELSE 'INI' END,v.id_voucher,v.fecha_creacion)
  FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o JOIN public.pag_vouchers v USING(id_voucher) JOIN public.pag_pagos p ON p.id_pago=o.id_pago JOIN public.ven_ventas ve USING(id_venta)
  WHERE o.subsanado_en>=now()-interval '30 days' AND EXISTS(SELECT 1 FROM actor) AND EXISTS(SELECT 1 FROM roles_actor WHERE codigo IN ('FINANZAS','GERENCIA','ADMINISTRADOR')) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
  UNION
  SELECT 'reserva:'||n.id_notificacion id,n.titulo::text titulo,n.mensaje::text mensaje,n.fecha_generacion fecha,n.url_destino::text ruta
  FROM public.not_notificaciones n JOIN public.cfg_tipos_notificacion t USING(id_tipo_notificacion)
  JOIN actor a ON a.id_persona=n.id_persona
  WHERE n.activo AND n.referencia_modulo='CRM' AND ((t.codigo='RESERVA_VENCIDA' AND n.referencia_entidad='RESERVA') OR (t.codigo='GENERAL' AND n.referencia_entidad='CAMBIO_RESERVA'))
  AND (n.fecha_expiracion IS NULL OR n.fecha_expiracion>now())
  UNION
  SELECT 'lote-liberado:'||l.id_solicitud,'Lote disponible nuevamente',
   'El lote '||l.lote||' del proyecto '||l.proyecto||' se encuentra disponible nuevamente para su comercialización.',l.fecha,'/plano'
  FROM liberados l WHERE EXISTS(SELECT 1 FROM actor a WHERE a.id_asesor IS NOT NULL)
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'lots.view'::varchar),false)
  UNION
  SELECT 'cliente-anulado:'||c.id_solicitud,'Operación de cliente anulada',
   'La operación '||c.operacion||' de tu cliente fue anulada. Consulta el expediente ANU-'||lpad(c.id_solicitud::text,6,'0')||'.',c.fecha,
   CASE WHEN public.fn_crm_puede_consultar_operacion_anulacion_v1(p_actor,c.tipo_operacion,coalesce(c.id_venta,c.id_reserva))
     THEN '/anulaciones?expediente='||c.id_solicitud ELSE '/ventas' END
  FROM cierres c JOIN public.inm_lotes l ON l.id_lote=c.id_lote
  WHERE EXISTS(SELECT 1 FROM actor a WHERE a.id_asesor IS NOT NULL AND (
   (c.tipo_operacion='VENTA' AND EXISTS(SELECT 1 FROM public.com_ventas_asesores va WHERE va.id_venta=c.id_venta AND va.id_asesor=a.id_asesor AND va.es_principal))
   OR (c.tipo_operacion='SEPARACION' AND EXISTS(
     SELECT 1 FROM public.crm_prospectos pro
     JOIN public.crm_prospectos_intereses i ON i.id_prospecto=pro.id_prospecto AND i.id_proyecto=l.id_proyecto AND i.activo
     JOIN public.com_asignaciones_prospecto ap ON ap.id_prospecto=pro.id_prospecto AND ap.id_asesor=a.id_asesor
     WHERE pro.id_persona=c.id_cliente_persona AND ap.fecha_fin IS NULL AND ap.fecha_asignacion<=c.fecha
       AND public.fn_crm_puede_consultar_prospecto(p_actor,pro.id_prospecto)
   ))
  ))
  UNION
  SELECT 'venta-observada:'||o.id_observacion,'Comprobante de venta observado',
   v.codigo||' · Motivo: '||o.motivo,o.fecha,'/ventas?tab=subsanaciones&operacion=VENTA-'||v.id_venta
  FROM public.ven_ventas v JOIN public.cfg_estados_venta e USING(id_estado_venta)
  CROSS JOIN LATERAL sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(v.id_venta) o
  WHERE e.codigo IN ('PENDIENTE','CONTRATADA') AND public.fn_crm_puede_consultar_venta_v1(p_actor,v.id_venta)
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.create'::varchar),false)
    AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.scope_all'::varchar),false)
      OR EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN actor a ON a.id_asesor=va.id_asesor WHERE va.id_venta=v.id_venta AND va.es_principal))
  UNION
  SELECT 'venta-subsanada:'||s.id_carga,'Subsanación de venta recibida',
    v.codigo||' · Comprobante corregido, pendiente de nueva revisión.',s.finalizado_en,'/finanzas?tab=ingresos&subtab=ventas&venta='||v.id_venta||'&codigo='||v.codigo
  FROM sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 s
  JOIN public.ven_ventas v USING(id_venta) JOIN public.cfg_estados_venta e USING(id_estado_venta)
  JOIN public.ven_ventas_comprobantes c ON c.id_comprobante=s.id_comprobante_resultado
  WHERE s.finalizado_en IS NOT NULL AND c.estado_revision='PENDIENTE' AND e.codigo IN ('PENDIENTE','CONTRATADA')
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
    AND EXISTS(SELECT 1 FROM actor)
  UNION
  SELECT 'sep-observada:'||o.id_voucher,'Separación observada',r.codigo||' · Motivo: '||o.motivo,o.fecha,'/ventas?tab=subsanaciones&operacion=SEPARACION-'||r.id_reserva
  FROM sgi_finanzas_privado.separacion_observaciones_v1 o JOIN public.ven_reservas r USING(id_reserva) JOIN public.cfg_estados_reserva er USING(id_estado_reserva) JOIN public.pag_vouchers v USING(id_voucher) JOIN public.cfg_estados_voucher e USING(id_estado_voucher)
  WHERE o.subsanado_en IS NULL AND er.codigo='PENDIENTE' AND r.fecha_vencimiento>now() AND v.activo AND e.codigo='PENDIENTE'
    AND public.fn_crm_puede_ver_comprobantes_separacion_v2(p_actor,r.id_reserva) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.create'::varchar),false)
  UNION
  SELECT 'sep-subsanada:'||o.id_voucher_nuevo,'Subsanación de separación recibida',r.codigo||' · Nuevo comprobante pendiente de revisión.',o.subsanado_en,'/finanzas'
  FROM sgi_finanzas_privado.separacion_observaciones_v1 o JOIN public.ven_reservas r USING(id_reserva) JOIN public.pag_vouchers v ON v.id_voucher=o.id_voucher_nuevo JOIN public.cfg_estados_voucher e USING(id_estado_voucher)
  WHERE o.subsanado_en IS NOT NULL AND v.activo AND e.codigo='PENDIENTE'
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false) AND EXISTS(SELECT 1 FROM actor) AND v.id_usuario_carga<>p_actor
  UNION
  SELECT 'sep-grupo-observada:'||v.id_voucher,'Abono de separación observado',r.codigo||' · Motivo: '||coalesce(v.motivo_rechazo,'Consulta el abono.'),v.fecha_validacion,'/ventas?tab=subsanaciones&operacion=SEPARACION-'||rep.id_reserva
  FROM public.pag_vouchers v JOIN public.cfg_estados_voucher e USING(id_estado_voucher) JOIN public.pag_pagos p USING(id_pago) JOIN public.pag_separaciones_grupo_abonos_v1 a USING(id_pago) JOIN public.ven_separaciones_grupo_v1 g USING(id_grupo)
  JOIN LATERAL (SELECT min(gl.id_reserva) id_reserva FROM public.ven_separaciones_grupo_lotes_v1 gl WHERE gl.id_grupo=g.id_grupo) rep ON true
  JOIN public.ven_reservas r ON r.id_reserva=rep.id_reserva
  WHERE v.activo AND e.codigo='RECHAZADO' AND g.estado='REQUIERE_REVISION'
    AND public.fn_crm_puede_ver_comprobantes_separacion_v2(p_actor,r.id_reserva) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.create'::varchar),false)
  UNION
  SELECT 'sep-grupo-subsanada:'||v.id_voucher,'Subsanación de abono recibida',r.codigo||' · Nuevo comprobante pendiente de revisión.',v.fecha_carga,'/finanzas'
  FROM public.pag_vouchers v JOIN public.cfg_estados_voucher e USING(id_estado_voucher) JOIN public.pag_pagos p USING(id_pago) JOIN public.pag_separaciones_grupo_abonos_v1 a USING(id_pago) JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
  WHERE v.activo AND e.codigo='PENDIENTE' AND v.numero_version>1
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false) AND EXISTS(SELECT 1 FROM actor) AND v.id_usuario_carga<>p_actor
  UNION
  SELECT 'venta-rechazada:'||r.id_venta,'Venta rechazada definitivamente',v.codigo||' · Motivo: '||r.motivo,r.fecha,'/ventas'
  FROM sgi_finanzas_privado.ventas_rechazos_definitivos_v1 r JOIN public.ven_ventas v USING(id_venta)
  WHERE r.fecha>=now()-interval '30 days' AND public.fn_crm_puede_consultar_venta_v1(p_actor,v.id_venta)
   AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.scope_all'::varchar),false)
    OR EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN actor a ON a.id_asesor=va.id_asesor WHERE va.id_venta=v.id_venta AND va.es_principal))
  UNION
  SELECT 'lote-rechazo:'||r.id_venta,'Lote disponible nuevamente','El lote '||l.codigo||' del proyecto '||pr.nombre||' está disponible nuevamente.',r.fecha,'/plano'
  FROM sgi_finanzas_privado.ventas_rechazos_definitivos_v1 r JOIN public.ven_ventas v USING(id_venta) JOIN public.inm_lotes l USING(id_lote)
  JOIN public.cfg_estados_lote e USING(id_estado_lote) JOIN public.inm_proyectos pr USING(id_proyecto)
  WHERE r.fecha>=now()-interval '30 days' AND l.activo AND e.codigo='DISPONIBLE'
   AND EXISTS(SELECT 1 FROM actor a WHERE a.id_asesor IS NOT NULL) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'lots.view'::varchar),false)
   AND (SELECT max(h.fecha_cambio) FROM public.inm_lotes_historial_estado h WHERE h.id_lote=l.id_lote AND h.id_estado_nuevo=l.id_estado_lote)=r.fecha
  UNION
  SELECT 'cuota-rechazada:'||v.id_voucher,'Pago de cuota rechazado',
    ve.codigo||' · Motivo: '||coalesce(v.motivo_rechazo,'Consulte el comprobante.'),v.fecha_validacion,'/financiamiento'
  FROM public.pag_vouchers v JOIN public.cfg_estados_voucher ev USING(id_estado_voucher)
  JOIN public.pag_pagos p USING(id_pago) JOIN public.cfg_estados_pago ep USING(id_estado_pago)
  JOIN public.ven_ventas ve ON ve.id_venta=p.id_venta
  WHERE v.activo AND ev.codigo='RECHAZADO' AND ep.codigo='ANULADO' AND p.id_plan_pago IS NOT NULL AND p.id_reserva IS NULL
    AND v.fecha_validacion>=now()-interval '30 days'
    AND public.fn_crm_puede_consultar_venta_v1(p_actor,ve.id_venta)
    AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.scope_all'::varchar),false)
      OR EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN actor a ON a.id_asesor=va.id_asesor WHERE va.id_venta=ve.id_venta AND va.es_principal))
 )
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.fecha DESC,x.id),'[]'::jsonb))
 FROM (SELECT * FROM avisos ORDER BY fecha DESC,id LIMIT 100) x
 );
END; $function$;

CREATE OR REPLACE FUNCTION public.sp_portal_cliente_vouchers_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_resumen jsonb;
  v_operaciones jsonb;
  v_metodos jsonb;
  v_comprobantes jsonb;
  v_amortizaciones jsonb;
BEGIN
  v_resumen := public.sp_portal_cliente_resumen_v1(p_actor);

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'idVenta',(op.value->>'id_venta')::bigint,
    'codigoVenta',op.value->>'codigo_venta',
    'proyecto',op.value->>'proyecto',
    'manzana',op.value->>'manzana',
    'numeroLote',op.value->>'numero_lote',
    'planActivo',(op.value->'financiamiento'->>'idPlanPago') IS NOT NULL,
    'idPlan',(op.value->'financiamiento'->>'idPlanPago')::bigint,
    'saldoInicial',coalesce((op.value->'financiamiento'->>'saldoInicial')::numeric,0),
    'cuotas',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'idCuota',c.id_cuota,'numero',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(c.id_cuota),
        'fechaVencimiento',to_char(c.fecha_vencimiento,'YYYY-MM-DD'),
        'saldo',public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota),
        'enRevision',sgi_finanzas_privado.fn_fin_cuota_grupo_disponible_v2(c.id_plan_pago,c.id_cuota,NULL::uuid) IS NULL
      ) ORDER BY c.numero_cuota)
      FROM public.pag_cuotas c
      JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=c.id_estado_cuota
      WHERE c.id_plan_pago=(op.value->'financiamiento'->>'idPlanPago')::bigint
        AND ec.codigo NOT IN ('ANULADA','SUSTITUIDA')
        AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)>0
    ),'[]'::jsonb)
  ) ORDER BY (op.value->>'id_venta')::bigint),'[]'::jsonb)
  INTO v_operaciones
  FROM jsonb_array_elements(v_resumen->'operaciones') op(value);

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'idMetodoPago',m.id_metodo_pago,'nombre',m.nombre,'codigo',m.codigo)
    ORDER BY m.id_metodo_pago),'[]'::jsonb)
  INTO v_metodos
  FROM public.cfg_metodos_pago m WHERE m.activo;

  WITH autorizadas AS (
    SELECT DISTINCT (o.value->>'id_venta')::bigint AS id_venta
    FROM jsonb_array_elements(v_resumen->'operaciones') o(value)
  ), cargas AS (
    SELECT c.id_venta,c.id_cuota,c.id_pago,c.id_voucher,
      'CUOTA'::text AS destino
    FROM public.pag_cargas_voucher_cuota c
    WHERE c.id_voucher IS NOT NULL
    UNION ALL
    SELECT c.id_venta,NULL::bigint,c.id_pago,c.id_voucher,
      'INICIAL'::text
    FROM public.pag_cargas_voucher_inicial_v1 c
    WHERE c.id_voucher IS NOT NULL
    UNION ALL
    SELECT a.id_venta,NULL::bigint,x.id_pago,x.id_voucher,'PREPAGO'::text
    FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x JOIN sgi_finanzas_privado.pag_solicitudes_prepago_v1 a USING(id_solicitud)
    WHERE a.estado IN ('APLICADA','REVERTIDA')
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'idVoucher',v.id_voucher,'codigoVoucher',sgi_finanzas_privado.fn_codigo_fin_v1('VOU',CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUO' WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INI' WHEN c.destino='PREPAGO' THEN 'PRE' WHEN p.id_reserva IS NOT NULL THEN 'SEP' ELSE 'OTR' END,v.id_voucher,v.fecha_creacion),
    'idVenta',p.id_venta,'codigoVenta',venta.codigo,
    'destino',c.destino,'numeroCuota',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(q.id_cuota),'idCuota',q.id_cuota,'idPlan',p.id_plan_pago,
    'estadoPrepago',CASE WHEN c.destino='PREPAGO' THEN (SELECT a.estado FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x USING(id_solicitud) WHERE x.id_pago=p.id_pago) END,
    'monto',p.monto,'metodoPago',mp.nombre,'cuentaDeclarada',(SELECT c.nombre FROM public.fin_cuentas_financieras c WHERE c.id_cuenta_financiera=p.id_cuenta_declarada),
    'fechaOperacion',to_char(p.fecha_operacion AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
    'fechaRegistro',to_char(v.fecha_carga AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
    'fechaRevision',CASE WHEN v.fecha_validacion IS NULL THEN NULL
      ELSE to_char(v.fecha_validacion AT TIME ZONE 'America/Lima','YYYY-MM-DD') END,
    'estadoVoucher',ev.codigo,'estadoPago',ep.codigo,'idCuentaDeclarada',p.id_cuenta_declarada,'idMetodoPago',p.id_metodo_pago,'codigoMetodo',mp.codigo,'subsanado',EXISTS(SELECT 1 FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.id_cliente=p_actor AND o.subsanado_en IS NOT NULL),'observacionPendiente',EXISTS(SELECT 1 FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.id_cliente=p_actor AND o.cerrado_en IS NULL),'motivoObservacion',(SELECT o.motivo FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.id_cliente=p_actor AND o.cerrado_en IS NULL),'idObservacion',(SELECT o.id_observacion FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.id_cliente=p_actor AND o.cerrado_en IS NULL),
    'montoAplicado',coalesce((
      SELECT sum(a.monto_aplicado)
      FROM public.pag_aplicaciones_pago a
      WHERE a.id_pago=p.id_pago AND a.id_plan_pago=p.id_plan_pago
        AND a.activo AND ep.codigo='CONFIRMADO'
    ),0),
    'numeroOperacion',p.numero_operacion,
    'nombreArchivo',v.nombre_archivo_original,
    'motivoRechazo',CASE WHEN ev.codigo='RECHAZADO' THEN v.motivo_rechazo ELSE NULL END
  ) ORDER BY v.fecha_carga DESC,v.id_voucher DESC),'[]'::jsonb)
  INTO v_comprobantes
  FROM cargas c
  JOIN autorizadas propia ON propia.id_venta=c.id_venta
  JOIN public.pag_vouchers v ON v.id_voucher=c.id_voucher
    AND v.id_pago=c.id_pago AND v.activo
  JOIN public.pag_pagos p ON p.id_pago=c.id_pago
    AND p.id_venta=c.id_venta AND p.id_reserva IS NULL
  JOIN public.ven_ventas venta ON venta.id_venta=p.id_venta
  JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
  JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
  JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
  LEFT JOIN public.pag_cuotas q ON q.id_cuota=c.id_cuota
    AND q.id_plan_pago=p.id_plan_pago;

  -- Historial de evidencias de prepago: nunca fabrica un pago ni un voucher contable.
  SELECT coalesce(jsonb_agg(jsonb_build_object(
   'idSolicitud',a.id_solicitud,'idCarga',e.id_carga,'idVenta',a.id_venta,'codigoVenta',venta.codigo,
   'codigoSolicitud',sgi_finanzas_privado.fn_codigo_solicitud_prepago_v1(a.numero_publico,a.creado_en),
   'codigoPago',p.codigo,'idVoucher',x.id_voucher,'modalidad',a.modalidad,
   'estado',CASE WHEN x.id_solicitud IS NOT NULL AND rect.id_solicitud IS NOT NULL THEN 'RECTIFICADA' WHEN x.id_solicitud IS NOT NULL THEN 'APLICADA' ELSE e.estado END,
   'monto',e.monto_declarado,'fechaRegistro',to_char(e.recibido_en AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
   'fechaOperacion',e.fecha_declarada,'metodo',mp.nombre,'cuenta',coalesce(cd.nombre,cv.nombre),
   'numeroOperacion',e.numero_declarado,'nombreArchivo',e.nombre_archivo,'mensaje',e.mensaje,
   'capitalAntes',a.capital_antes,'capitalDespues',a.simulacion->'capitalDespues',
   'cuotaReferencia',a.simulacion->'cuotaReferencia','cantidadCuotas',a.simulacion->'cantidadCuotas',
   'ahorro',coalesce(a.simulacion->'ahorroTotalIntereses',a.simulacion->'ahorroEstimado')
  ) ORDER BY e.recibido_en DESC,e.id_carga),'[]'::jsonb)
  INTO v_amortizaciones
  FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a
  JOIN public.ven_ventas venta USING(id_venta)
  JOIN sgi_finanzas_privado.pag_evidencias_prepago_v1 e USING(id_solicitud)
  JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=e.id_metodo_pago
  LEFT JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x ON x.id_carga=e.id_carga
  LEFT JOIN sgi_finanzas_privado.pag_rectificaciones_prepago_v1 rect ON rect.id_solicitud=a.id_solicitud
  LEFT JOIN public.pag_pagos p ON p.id_pago=x.id_pago
  LEFT JOIN public.fin_cuentas_financieras cd ON cd.id_cuenta_financiera=e.id_cuenta_declarada
  LEFT JOIN public.fin_cuentas_financieras cv ON cv.id_cuenta_financiera=e.id_cuenta_verificada
  WHERE a.id_actor=p_actor AND e.id_actor=p_actor AND e.estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA')
    AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_operaciones) o WHERE (o->>'idVenta')::bigint=a.id_venta);
  RETURN jsonb_build_object(
    'operaciones',v_operaciones,'metodos',v_metodos,
    'cuentas',CASE WHEN EXISTS(SELECT 1 FROM jsonb_array_elements(v_operaciones) o WHERE (o->>'planActivo')::boolean) THEN sgi_finanzas_privado.fn_portal_catalogo_cuentas_v1() ELSE '[]'::jsonb END,
    'amortizaciones',v_amortizaciones,'comprobantes',v_comprobantes,'total',jsonb_array_length(v_comprobantes),
    'moneda','PEN',
    'advertencia','Registrar un voucher no acredita ni descuenta una cuota. Finanzas revisa el archivo y solo las aplicaciones confirmadas reducen el saldo.'
  );
END;
$function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_listar_vouchers_destino_v2(p_actor bigint, p_estado character varying DEFAULT 'TODOS'::character varying, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20, p_destino character varying DEFAULT 'TODOS'::character varying, p_proyecto bigint DEFAULT NULL::bigint, p_metodo character varying DEFAULT 'TODOS'::character varying, p_desde date DEFAULT NULL::date, p_hasta date DEFAULT NULL::date, p_cuenta bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_estado varchar:=coalesce(nullif(btrim(p_estado),''),'TODOS');
 v_busqueda text:=coalesce(nullif(btrim(p_busqueda),''),'');
 v_total integer;
 v_items jsonb;
BEGIN
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
     p_actor,'finance.view'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|No tiene acceso a comprobantes financieros.'; END IF;
 IF (p_proyecto IS NOT NULL AND p_proyecto<=0) OR (p_cuenta IS NOT NULL AND p_cuenta<=0) OR p_metodo IS NULL OR (p_metodo<>'TODOS' AND NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE codigo=p_metodo)) OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta) THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros inválidos.'; END IF;
  IF p_destino IS NULL OR p_destino NOT IN('TODOS','CUOTA','INICIAL','HISTORICO') OR v_estado NOT IN('TODOS','PENDIENTE','APROBADO','RECHAZADO')
    OR p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 10000
    OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100
    OR length(v_busqueda)>120
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de comprobantes incorrectos.'; END IF;

 WITH disponibles AS (
   SELECT v.id_voucher,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('VOU-CUO-'||to_char(v.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,greatest(6,length(v.id_voucher::text)),'0')) ELSE v.codigo END AS codigo_voucher,ev.codigo AS estado_voucher,
      ev.nombre AS nombre_estado_voucher,
      CASE WHEN ev.codigo='PENDIENTE' AND pe.codigo='REGISTRADO' THEN sgi_finanzas_privado.fn_fin_cuota_previa_revision_v1(v.id_voucher) END AS cuota_previa_revision,
      (SELECT min(q.fecha_vencimiento) FROM sgi_finanzas_privado.fn_fin_cuotas_revision_v1(p.id_plan_pago) d JOIN public.pag_cuotas q USING(id_cuota) WHERE d.id_voucher=v.id_voucher) AS vencimiento_prioridad,
      (sgi_finanzas_privado.fn_cliente_origen_voucher_v1(v.id_voucher) IS NOT NULL) AS subsanable_portal, EXISTS(SELECT 1 FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.cerrado_en IS NULL) AS observacion_pendiente, EXISTS(SELECT 1 FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.subsanado_en IS NOT NULL) AS subsanado, (SELECT o.motivo FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.cerrado_en IS NULL) AS motivo_observacion,p.id_pago,p.fecha_operacion,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ELSE p.codigo END AS codigo_pago,p.id_venta,p.id_plan_pago,
      ve.codigo AS codigo_venta,p.monto AS monto_pago,
      pe.codigo AS estado_pago,
      mp.nombre AS metodo_pago,mp.codigo AS codigo_metodo,p.numero_operacion,mon.codigo AS moneda,
      l.codigo AS lote,ip.nombre AS proyecto,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INICIAL'
        WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUOTA'
        ELSE 'HISTORICO' END AS tipo_destino,
      (SELECT cc.id_cuota FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher LIMIT 1) AS id_cuota,
      (SELECT cu.numero_cuota FROM public.pag_cargas_voucher_cuota cc JOIN public.pag_cuotas cu USING(id_cuota) WHERE cc.id_voucher=v.id_voucher LIMIT 1) AS numero_cuota,
      (SELECT jsonb_agg(jsonb_build_object('idCuota',d.id_cuota,'numero',cu.numero_cuota,'monto',d.monto) ORDER BY cu.numero_cuota) FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 d JOIN public.pag_cuotas cu USING(id_cuota) JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS cuotas,
      (SELECT jsonb_agg(jsonb_build_object('idArchivo',a.id_archivo,'nombre',a.nombre) ORDER BY a.posicion) FROM sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 a JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS archivos,
      coalesce(p.id_cuenta_declarada,(SELECT g.id_cuenta FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher)) AS id_cuenta_declarada,sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)) AS cuenta_receptora,
      coalesce((SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo),0) AS monto_aplicado,
      EXISTS(SELECT 1 FROM public.fin_movimientos fm JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero) WHERE fm.id_pago=p.id_pago AND em.codigo='CONFIRMADO') AS conciliado,
      v.numero_version,v.nombre_archivo_original AS nombre_archivo,
      v.tipo_mime,v.tamanio_bytes,v.fecha_carga,v.fecha_validacion,
      v.motivo_rechazo,v.observaciones_validacion,
      COALESCE(titular.nombre_cliente,'') AS nombre_cliente,
      COALESCE(obj.archivo_presente,false) AND coalesce((SELECT sgi_finanzas_privado.fn_fin_cuotas_archivos_ok_v2(g.id_carga) FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher),true) AS archivo_disponible
   FROM public.pag_vouchers v
   JOIN public.pag_pagos p ON p.id_pago=v.id_pago
     AND p.id_reserva IS NULL AND p.id_venta IS NOT NULL
     AND p.id_plan_pago IS NOT NULL
   JOIN public.ven_ventas ve ON ve.id_venta=p.id_venta
   JOIN public.cfg_monedas mon ON mon.id_moneda=p.id_moneda
   LEFT JOIN public.inm_lotes l ON l.id_lote=ve.id_lote
   LEFT JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
   JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
   JOIN public.cfg_estados_pago pe ON pe.id_estado_pago=p.id_estado_pago
   JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
   LEFT JOIN LATERAL (
     SELECT trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) AS nombre_cliente
     FROM public.ven_ventas_clientes vc
     JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
     JOIN public.core_personas per ON per.id_persona=cl.id_persona
     WHERE vc.id_venta=p.id_venta AND vc.titular=true
     ORDER BY vc.id_cliente DESC LIMIT 1
   ) titular ON true
   LEFT JOIN LATERAL (
     SELECT true AS archivo_presente
     FROM storage.objects o
     WHERE o.bucket_id='vouchers-ventas-private' AND o.name=v.clave_archivo
       AND o.archived_at IS NULL AND o.is_delete_marker=false
       AND v.clave_archivo ~
         '^ventas/p-[0-9]+/l-[0-9]+/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\.(pdf|jpg|png|webp)$'
       AND lower(coalesce(o.metadata->>'mimetype',''))=v.tipo_mime
       AND coalesce((o.metadata->>'size')::bigint,0)=v.tamanio_bytes
       AND coalesce(v.tamanio_bytes,0) BETWEEN 1 AND 5242880
     LIMIT 1
   ) obj ON true
   WHERE v.activo=true AND (p_proyecto IS NULL OR ip.id_proyecto=p_proyecto) AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_desde IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date>=p_desde) AND (p_hasta IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date<=p_hasta) AND (p_cuenta IS NULL OR sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)=p_cuenta)
     AND (p_destino='TODOS' OR p_destino=(CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INICIAL'
        WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUOTA'
        ELSE 'HISTORICO' END))
     AND (v_estado='TODOS' OR ev.codigo=v_estado)
     AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
       OR p.codigo ILIKE '%'||v_busqueda||'%'
       OR (EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) AND (('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ILIKE '%'||v_busqueda||'%' OR ('VOU-CUO-'||to_char(v.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,greatest(6,length(v.id_voucher::text)),'0')) ILIKE '%'||v_busqueda||'%'))
       OR ve.codigo ILIKE '%'||v_busqueda||'%'
       OR coalesce(titular.nombre_cliente,'') ILIKE '%'||v_busqueda||'%')
 )
 SELECT count(*)::integer INTO v_total FROM disponibles;

 WITH disponibles AS (
   SELECT v.id_voucher,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('VOU-CUO-'||to_char(v.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,greatest(6,length(v.id_voucher::text)),'0')) ELSE v.codigo END AS codigo_voucher,ev.codigo AS estado_voucher,
      ev.nombre AS nombre_estado_voucher,
      CASE WHEN ev.codigo='PENDIENTE' AND pe.codigo='REGISTRADO' THEN sgi_finanzas_privado.fn_fin_cuota_previa_revision_v1(v.id_voucher) END AS cuota_previa_revision,
      (SELECT min(q.fecha_vencimiento) FROM sgi_finanzas_privado.fn_fin_cuotas_revision_v1(p.id_plan_pago) d JOIN public.pag_cuotas q USING(id_cuota) WHERE d.id_voucher=v.id_voucher) AS vencimiento_prioridad,
      (sgi_finanzas_privado.fn_cliente_origen_voucher_v1(v.id_voucher) IS NOT NULL) AS subsanable_portal, EXISTS(SELECT 1 FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.cerrado_en IS NULL) AS observacion_pendiente, EXISTS(SELECT 1 FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.subsanado_en IS NOT NULL) AS subsanado, (SELECT o.motivo FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.cerrado_en IS NULL) AS motivo_observacion,p.id_pago,p.fecha_operacion,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ELSE p.codigo END AS codigo_pago,p.id_venta,p.id_plan_pago,
      ve.codigo AS codigo_venta,p.monto AS monto_pago,
      pe.codigo AS estado_pago,mp.nombre AS metodo_pago,mp.codigo AS codigo_metodo,p.numero_operacion,mon.codigo AS moneda,
      l.codigo AS lote,ip.nombre AS proyecto,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INICIAL'
        WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUOTA'
        ELSE 'HISTORICO' END AS tipo_destino,
      (SELECT cc.id_cuota FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher LIMIT 1) AS id_cuota,
      (SELECT cu.numero_cuota FROM public.pag_cargas_voucher_cuota cc JOIN public.pag_cuotas cu USING(id_cuota) WHERE cc.id_voucher=v.id_voucher LIMIT 1) AS numero_cuota,
      (SELECT jsonb_agg(jsonb_build_object('idCuota',d.id_cuota,'numero',cu.numero_cuota,'monto',d.monto) ORDER BY cu.numero_cuota) FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 d JOIN public.pag_cuotas cu USING(id_cuota) JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS cuotas,
      (SELECT jsonb_agg(jsonb_build_object('idArchivo',a.id_archivo,'nombre',a.nombre) ORDER BY a.posicion) FROM sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 a JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS archivos,
      coalesce(p.id_cuenta_declarada,(SELECT g.id_cuenta FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher)) AS id_cuenta_declarada,sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)) AS cuenta_receptora,
      coalesce((SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo),0) AS monto_aplicado,
      EXISTS(SELECT 1 FROM public.fin_movimientos fm JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero) WHERE fm.id_pago=p.id_pago AND em.codigo='CONFIRMADO') AS conciliado,
      v.numero_version,v.nombre_archivo_original AS nombre_archivo,
      v.tipo_mime,v.tamanio_bytes,v.fecha_carga,v.fecha_validacion,
      v.motivo_rechazo,v.observaciones_validacion,
      coalesce(titular.nombre_cliente,'') AS nombre_cliente,
      coalesce(obj.archivo_presente,false) AND coalesce((SELECT sgi_finanzas_privado.fn_fin_cuotas_archivos_ok_v2(g.id_carga) FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher),true) AS archivo_disponible
   FROM public.pag_vouchers v
   JOIN public.pag_pagos p ON p.id_pago=v.id_pago
     AND p.id_reserva IS NULL AND p.id_venta IS NOT NULL
     AND p.id_plan_pago IS NOT NULL
   JOIN public.ven_ventas ve ON ve.id_venta=p.id_venta
   JOIN public.cfg_monedas mon ON mon.id_moneda=p.id_moneda
   LEFT JOIN public.inm_lotes l ON l.id_lote=ve.id_lote
   LEFT JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
   JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
   JOIN public.cfg_estados_pago pe ON pe.id_estado_pago=p.id_estado_pago
   JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
   LEFT JOIN LATERAL (
     SELECT trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) AS nombre_cliente
     FROM public.ven_ventas_clientes vc
     JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
     JOIN public.core_personas per ON per.id_persona=cl.id_persona
     WHERE vc.id_venta=p.id_venta AND vc.titular=true
     ORDER BY vc.id_cliente DESC LIMIT 1
   ) titular ON true
   LEFT JOIN LATERAL (
     SELECT true AS archivo_presente
     FROM storage.objects o
     WHERE o.bucket_id='vouchers-ventas-private' AND o.name=v.clave_archivo
       AND o.archived_at IS NULL AND o.is_delete_marker=false
       AND v.clave_archivo ~
         '^ventas/p-[0-9]+/l-[0-9]+/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\.(pdf|jpg|png|webp)$'
       AND lower(coalesce(o.metadata->>'mimetype',''))=v.tipo_mime
       AND coalesce((o.metadata->>'size')::bigint,0)=v.tamanio_bytes
       AND coalesce(v.tamanio_bytes,0) BETWEEN 1 AND 5242880
     LIMIT 1
   ) obj ON true
   WHERE v.activo=true AND (p_proyecto IS NULL OR ip.id_proyecto=p_proyecto) AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_desde IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date>=p_desde) AND (p_hasta IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date<=p_hasta) AND (p_cuenta IS NULL OR sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)=p_cuenta)
     AND (p_destino='TODOS' OR p_destino=(CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INICIAL'
        WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUOTA'
        ELSE 'HISTORICO' END))
     AND (v_estado='TODOS' OR ev.codigo=v_estado)
     AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
       OR p.codigo ILIKE '%'||v_busqueda||'%'
       OR (EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) AND (('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ILIKE '%'||v_busqueda||'%' OR ('VOU-CUO-'||to_char(v.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,greatest(6,length(v.id_voucher::text)),'0')) ILIKE '%'||v_busqueda||'%'))
       OR ve.codigo ILIKE '%'||v_busqueda||'%'
       OR coalesce(titular.nombre_cliente,'') ILIKE '%'||v_busqueda||'%')
 )
 SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY CASE WHEN estado_voucher='PENDIENTE' AND estado_pago='REGISTRADO' THEN 0 ELSE 1 END, CASE WHEN estado_voucher='PENDIENTE' THEN vencimiento_prioridad END ASC NULLS LAST, CASE WHEN estado_voucher='PENDIENTE' THEN fecha_carga END ASC NULLS LAST,id_voucher DESC),'[]'::jsonb)
 INTO v_items
 FROM (
   SELECT * FROM disponibles ORDER BY CASE WHEN estado_voucher='PENDIENTE' AND estado_pago='REGISTRADO' THEN 0 ELSE 1 END, CASE WHEN estado_voucher='PENDIENTE' THEN vencimiento_prioridad END ASC NULLS LAST, CASE WHEN estado_voucher='PENDIENTE' THEN fecha_carga END ASC NULLS LAST,id_voucher DESC
   LIMIT p_tamano OFFSET (p_pagina-1)*p_tamano
 ) t;

 RETURN jsonb_build_object(
   'cuentasFiltro',sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),'proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre),'[]'::jsonb) FROM public.inm_proyectos pr),'items',v_items,'total',v_total,'pagina',p_pagina,'tamano',p_tamano,
   'paginas',greatest(1,ceil(v_total::numeric/p_tamano)::integer));
END;
$function$;

CREATE FUNCTION sgi_finanzas_privado.sp_portal_autorizar_voucher_v1(p_actor bigint,p_voucher bigint,p_carga uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE lista jsonb; info jsonb;
BEGIN
 IF p_actor IS NULL OR (p_voucher IS NULL)=(p_carga IS NULL) THEN RAISE EXCEPTION 'PORTAL_DOCUMENTO_NO_AUTORIZADO|Comprobante no disponible.'; END IF;
 lista:=public.sp_portal_cliente_vouchers_v1(p_actor);
 IF p_voucher IS NOT NULL THEN
  SELECT jsonb_build_object('bucket','vouchers-ventas-private','clave_archivo',v.clave_archivo,'nombre_archivo',v.nombre_archivo_original,'tipo_mime',v.tipo_mime)
  INTO info FROM public.pag_vouchers v JOIN storage.objects o ON o.bucket_id='vouchers-ventas-private' AND o.name=v.clave_archivo AND o.archived_at IS NULL AND NOT o.is_delete_marker
  WHERE v.id_voucher=p_voucher AND v.activo AND EXISTS(SELECT 1 FROM jsonb_array_elements(lista->'comprobantes') j WHERE (j->>'idVoucher')::bigint=p_voucher) AND lower(o.metadata->>'mimetype')=v.tipo_mime AND (o.metadata->>'size')::bigint=v.tamanio_bytes;
 ELSE
  SELECT jsonb_build_object('bucket','vouchers-ventas-private','clave_archivo',e.clave_archivo,'nombre_archivo',e.nombre_archivo,'tipo_mime',e.tipo_mime)
  INTO info FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 e JOIN storage.objects o ON o.bucket_id='vouchers-ventas-private' AND o.name=e.clave_archivo AND o.archived_at IS NULL AND NOT o.is_delete_marker
  WHERE e.id_carga=p_carga AND e.id_actor=p_actor AND EXISTS(SELECT 1 FROM jsonb_array_elements(lista->'amortizaciones') j WHERE (j->>'idCarga')::uuid=p_carga) AND lower(o.metadata->>'mimetype')=e.tipo_mime AND (o.metadata->>'size')::bigint=e.tamanio_bytes;
 END IF;
 IF info IS NULL THEN RAISE EXCEPTION 'PORTAL_DOCUMENTO_NO_AUTORIZADO|Comprobante no disponible.'; END IF;
 RETURN info;
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_portal_autorizar_voucher_v1(bigint,bigint,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_portal_autorizar_voucher_v1(bigint,bigint,uuid) TO sigi_app_user,sgi_backend_user;
COMMIT;
