-- 269: clasificación de prepagos, historial de cronogramas y bandeja de ventas.
BEGIN;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_historial_financiero_v4(p_actor bigint, p_busqueda text, p_concepto text, p_estado text, p_desde date, p_hasta date, p_proyecto text, p_moneda text, p_pagina integer, p_tamano integer, p_metodo text DEFAULT 'TODOS'::text, p_cuenta bigint DEFAULT NULL::bigint, p_direccion text DEFAULT 'TODOS'::text, p_periodo boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE v_resultado jsonb;
BEGIN
 IF p_actor IS NULL OR p_actor<=0 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 THEN RAISE EXCEPTION 'ACCESO_DENEGADO|Requiere finance.view.'; END IF;
 IF p_busqueda IS NULL OR length(p_busqueda)>120 OR p_proyecto IS NULL OR length(p_proyecto)>200
 OR p_concepto IS NULL OR length(p_concepto)>100
 OR p_direccion IS NULL OR p_direccion NOT IN ('TODOS','INGRESO','EGRESO')
 OR p_estado IS NULL OR p_estado NOT IN ('TODOS','CONFIRMADO','REGISTRADO','ANULADO','RECHAZADO','SIN_EFECTO','DEVUELTO','DEVUELTO_PARCIAL','RETENIDO','LIQUIDACION_ASOCIADA')
 OR p_moneda IS NULL OR (p_moneda <> 'TODAS' AND p_moneda !~ '^[A-Z]{3}$')
 OR p_periodo IS NULL OR (p_periodo AND (p_moneda='TODAS' OR p_desde IS NULL OR p_hasta IS NULL))
 OR p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 100000
 OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100
 OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta)
 THEN RAISE EXCEPTION 'FILTROS_INVALIDOS|Filtros del historial inválidos.'; END IF;

WITH f AS (
 SELECT CAST(p_busqueda AS text) texto,CAST(p_concepto AS text) concepto,CAST(p_estado AS text) estado,
 CAST(p_desde AS date) desde,CAST(p_hasta AS date) hasta,CAST(p_proyecto AS text) proyecto,
 CAST(p_moneda AS text) moneda,CAST(p_pagina AS integer) pagina,CAST(p_tamano AS integer) tamano
), pagos AS (
 SELECT p.id_pago AS "idPago",p.codigo,p.fecha_operacion AS "fechaOperacion",
 p.fecha_confirmacion AS "fechaConfirmacion",p.monto,ep.codigo AS estado,
 CASE WHEN p.id_reserva IS NOT NULL THEN 'SEPARACION' WHEN p.id_plan_pago IS NOT NULL THEN 'FINANCIAMIENTO'
 WHEN p.id_venta IS NOT NULL THEN 'VENTA' ELSE 'OTRO' END AS tipo,
 CASE WHEN p.id_reserva IS NOT NULL THEN 'SEPARACION'
 WHEN pre.modalidad='REDUCIR_CUOTA' THEN 'AMORTIZACION_CUOTA'
 WHEN pre.modalidad='REDUCIR_PLAZO' THEN 'AMORTIZACION_PLAZO'
 WHEN pre.modalidad='LIQUIDACION_TOTAL' THEN 'LIQUIDACION_ANTICIPADA'
 WHEN p.id_plan_pago IS NOT NULL AND EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_pago=p.id_pago) THEN 'INICIAL'
 WHEN p.id_plan_pago IS NOT NULL AND EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_pago=p.id_pago) THEN 'CUOTA'
 WHEN m.tipo_abono IN ('INICIAL','CONTADO') AND (
   EXISTS(SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 rv WHERE rv.id_pago=p.id_pago AND rv.id_venta=v.id_venta)
   OR EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_pago=p.id_pago AND d.id_venta=v.id_venta)
 ) THEN m.tipo_abono
 WHEN p.id_plan_pago IS NOT NULL AND EXISTS(SELECT 1 FROM public.pag_aplicaciones_pago a JOIN public.cfg_tipos_aplicacion_pago ta USING(id_tipo_aplicacion_pago)
   WHERE a.id_pago=p.id_pago AND a.activo AND ta.codigo='INICIAL') THEN 'INICIAL'
 WHEN p.id_plan_pago IS NOT NULL THEN 'FINANCIAMIENTO'
 WHEN p.id_venta IS NOT NULL AND mv.codigo='CONTADO' THEN 'CONTADO'
 WHEN p.id_venta IS NOT NULL THEN 'VENTA' ELSE 'OTRO' END AS concepto,
 v.codigo AS venta,r.codigo AS reserva,p.numero_operacion AS referencia,
 vo.codigo AS comprobante,vo.id_voucher AS "idVoucher",ev.codigo AS "estadoVoucher",
 coalesce(ap.aplicado,0)+coalesce(public.fn_sep_grupo_pago_aplicado_v1(p.id_pago),0) AS "montoAplicado",
 nullif(trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)),'') AS cliente,
 ip.nombre AS proyecto,l.codigo AS lote,mp.nombre AS "metodoPago",
 coalesce(cf.cuentas,sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago))) AS "cuentaReceptora",mp.codigo::text AS "codigoMetodo",sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago) AS "idCuentaReceptora",mon.codigo AS moneda,p.id_plan_pago AS "idPlanPago",
 'PAGO'::text AS origen,v.id_venta AS "idVenta",
 to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY') AS "anioPago",
 to_char(vo.fecha_creacion AT TIME ZONE 'America/Lima','YYYY') AS "anioVoucher"
 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
 LEFT JOIN LATERAL (SELECT a.modalidad FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 e JOIN sgi_finanzas_privado.pag_solicitudes_prepago_v1 a USING(id_solicitud) WHERE e.id_pago=p.id_pago LIMIT 1) pre ON true
 LEFT JOIN public.pag_planes_pago pp ON pp.id_plan_pago=p.id_plan_pago
 LEFT JOIN public.ven_ventas v ON v.id_venta=coalesce(p.id_venta,pp.id_venta)
 LEFT JOIN public.ven_ventas_medios_pago m ON m.id_venta=v.id_venta
 LEFT JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
 LEFT JOIN public.cfg_modalidades_venta mv ON mv.id_modalidad_venta=v.id_modalidad_venta
 LEFT JOIN public.inm_lotes l ON l.id_lote=coalesce(r.id_lote,v.id_lote)
 LEFT JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
 LEFT JOIN LATERAL (SELECT cl.id_persona FROM public.ven_ventas_clientes vc
 JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
 WHERE vc.id_venta=v.id_venta AND vc.titular ORDER BY vc.id_venta_cliente LIMIT 1) titular ON true
 LEFT JOIN public.core_personas per ON per.id_persona=coalesce(r.id_persona,titular.id_persona)
 LEFT JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
 LEFT JOIN public.cfg_monedas mon ON mon.id_moneda=p.id_moneda
 LEFT JOIN LATERAL (SELECT z.codigo,z.id_voucher,z.id_estado_voucher,z.fecha_creacion FROM public.pag_vouchers z
 WHERE z.id_pago=p.id_pago AND z.activo ORDER BY z.numero_version DESC,z.id_voucher DESC LIMIT 1) vo ON true
 LEFT JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=vo.id_estado_voucher
 LEFT JOIN LATERAL (SELECT sum(a.monto_aplicado) aplicado FROM public.pag_aplicaciones_pago a
 WHERE a.id_pago=p.id_pago AND a.activo) ap ON true
 LEFT JOIN LATERAL (SELECT string_agg(DISTINCT c.nombre,', ' ORDER BY c.nombre) cuentas
 FROM public.fin_movimientos fm JOIN public.fin_cuentas_financieras c ON c.id_cuenta_financiera=fm.id_cuenta_financiera
 JOIN public.cfg_estados_movimiento_financiero em ON em.id_estado_movimiento_financiero=fm.id_estado_movimiento_financiero
 WHERE fm.id_pago=p.id_pago AND em.codigo<>'ANULADO') cf ON true
), declarados AS (
 SELECT NULL::bigint AS "idPago", v.codigo, coalesce(rech.fecha,m.fecha_registro) AS "fechaOperacion",
 NULL::timestamptz AS "fechaConfirmacion", saldo.monto, CASE WHEN rech.id_venta IS NOT NULL THEN 'ANULADO' ELSE 'REGISTRADO' END AS estado,
 'VENTA' AS tipo,m.tipo_abono AS concepto,v.codigo AS venta,NULL::varchar AS reserva,
 m.numero_operacion AS referencia,NULL::varchar AS comprobante,NULL::bigint AS "idVoucher",
 NULL::varchar AS "estadoVoucher",0::numeric AS "montoAplicado",
 nullif(trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)),'') AS cliente,
 ip.nombre AS proyecto,l.codigo AS lote,mp.nombre AS "metodoPago",sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(m.id_cuenta_declarada) AS "cuentaReceptora",mp.codigo::text AS "codigoMetodo",m.id_cuenta_declarada AS "idCuentaReceptora",
 mon.codigo AS moneda,NULL::bigint AS "idPlanPago",CASE WHEN rech.id_venta IS NOT NULL THEN 'RECHAZO_VENTA' ELSE 'DECLARADO_VENTA' END::text AS origen,v.id_venta AS "idVenta",NULL::text AS "anioPago",NULL::text AS "anioVoucher"
 FROM public.ven_ventas_medios_pago m
 JOIN public.ven_ventas v ON v.id_venta=m.id_venta
 JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
 LEFT JOIN sgi_finanzas_privado.ventas_rechazos_definitivos_v1 rech ON rech.id_venta=v.id_venta
 JOIN public.cfg_modalidades_venta mv ON mv.id_modalidad_venta=v.id_modalidad_venta
 JOIN public.inm_lotes l ON l.id_lote=v.id_lote
 JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
 JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=m.id_metodo_pago
 JOIN public.cfg_monedas mon ON mon.id_moneda=v.id_moneda
 LEFT JOIN LATERAL (SELECT cl.id_persona FROM public.ven_ventas_clientes vc
 JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
 WHERE vc.id_venta=v.id_venta AND vc.titular ORDER BY vc.id_venta_cliente LIMIT 1) titular ON true
 LEFT JOIN public.core_personas per ON per.id_persona=titular.id_persona
 CROSS JOIN LATERAL (
   SELECT greatest(m.monto_pendiente_revision-coalesce(sum(pg.monto),0),0) AS monto
   FROM pagos pg WHERE pg."idVenta"=v.id_venta AND pg.concepto=m.tipo_abono AND pg.estado<>'ANULADO'
 ) saldo
 WHERE ((m.estado_revision IN ('PENDIENTE','APROBADO') AND ev.codigo<>'ANULADA' AND rech.id_venta IS NULL)
 OR (rech.id_venta IS NOT NULL AND ev.codigo='ANULADA' AND EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes vc WHERE vc.id_venta=v.id_venta)
 AND NOT EXISTS(SELECT 1 FROM public.pag_pagos pp WHERE pp.id_venta=v.id_venta OR (v.id_reserva IS NOT NULL AND pp.id_reserva=v.id_reserva) OR pp.id_plan_pago IN (SELECT id_plan_pago FROM public.pag_planes_pago WHERE id_venta=v.id_venta))))

 AND ((m.tipo_abono='INICIAL' AND mv.codigo='FINANCIADA') OR (m.tipo_abono='CONTADO' AND mv.codigo='CONTADO'))
 AND saldo.monto>0
 AND NOT EXISTS(SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 rv WHERE rv.id_venta=v.id_venta AND rv.id_pago IS NOT NULL)

), origenes AS (
 SELECT pg.*, 'PAGO:'||pg."idPago" AS "claveFila" FROM pagos pg
 UNION ALL
 SELECT d.*, CASE WHEN d.origen='RECHAZO_VENTA' THEN 'RECHAZO_VENTA:' ELSE 'DECLARADO:' END||d."idVenta" AS "claveFila" FROM declarados d
), codificados AS (
 SELECT o.*,CASE o.concepto WHEN 'SEPARACION' THEN 'SEP' WHEN 'INICIAL' THEN 'INI'
 WHEN 'CUOTA' THEN 'CUO' WHEN 'CONTADO' THEN 'CON' WHEN 'AMORTIZACION_CUOTA' THEN 'PRE' WHEN 'AMORTIZACION_PLAZO' THEN 'PRE' WHEN 'LIQUIDACION_ANTICIPADA' THEN 'PRE' ELSE 'OTR' END AS prefijo
 FROM origenes o
), base_cobros AS (
 SELECT c.*,
 CASE WHEN c.prefijo='PRE' THEN c.codigo::text WHEN c."idPago" IS NOT NULL THEN 'PAG-'||c.prefijo||'-'||c."anioPago"||'-'||
 lpad(c."idPago"::text,greatest(6,length(c."idPago"::text)),'0') END AS "codigoVisible",
 CASE WHEN c.prefijo='PRE' THEN c.comprobante::text WHEN c."idVoucher" IS NOT NULL THEN 'VOU-'||c.prefijo||'-'||c."anioVoucher"||'-'||
 lpad(c."idVoucher"::text,greatest(6,length(c."idVoucher"::text)),'0') END AS "comprobanteVisible"
 FROM codificados c
), liquidaciones_cerradas AS (
 SELECT s.id_solicitud,s.id_reserva,s.id_venta,v.id_reserva AS reserva_venta,
   l.recibido,l.devolucion,l.retencion,l.moneda,z.id_movimiento,z.id_evidencia_pago,z.fecha_cierre
 FROM public.crm_solicitudes_anulacion s
 JOIN public.crm_anulaciones_regularizacion z USING(id_solicitud)
 JOIN public.crm_anulaciones_liquidaciones l USING(id_solicitud)
 LEFT JOIN public.ven_ventas v ON v.id_venta=s.id_venta
 WHERE s.estado='EJECUTADA' AND z.fecha_cierre IS NOT NULL
 AND l.huella NOT LIKE 'OBSERVADA:%'
 AND (l.devolucion=0 OR EXISTS (
   SELECT 1 FROM public.fin_movimientos m JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero)
   WHERE m.id_movimiento=z.id_movimiento AND em.codigo='CONFIRMADO' AND m.monto=l.devolucion))
), base AS (
 SELECT b.*, 'INGRESO'::text AS direccion,NULL::bigint AS "idMovimiento",
 NULL::bigint AS "idSolicitud",NULL::bigint AS "idEvidencia",
 CASE WHEN b.estado<>'CONFIRMADO' OR li.cantidad=0 THEN NULL
      WHEN li.cantidad<>1 OR li.agrupado THEN 'LIQUIDACION_ASOCIADA'
      WHEN li.devuelto=li.recibido AND li.recibido>0 THEN 'DEVUELTO'
      WHEN li.devuelto>0 THEN 'DEVUELTO_PARCIAL'
      WHEN li.retencion>0 THEN 'RETENIDO' ELSE 'LIQUIDACION_ASOCIADA' END AS "situacionLiquidacion",
 li.items AS liquidaciones
 FROM base_cobros b
 LEFT JOIN public.pag_pagos p ON p.id_pago=b."idPago"
 LEFT JOIN LATERAL (
  SELECT count(*) cantidad,EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 ga WHERE ga.id_pago=p.id_pago) agrupado,
   sum(q.recibido) recibido,sum(q.devolucion) devuelto,sum(q.retencion) retencion,
   coalesce(jsonb_agg(jsonb_build_object('idSolicitud',q.id_solicitud,'recibido',q.recibido,'devolucion',q.devolucion,'retencion',q.retencion,'moneda',q.moneda) ORDER BY q.id_solicitud),'[]'::jsonb) items
  FROM liquidaciones_cerradas q
  WHERE p.id_pago IS NOT NULL AND (
    (NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 ga WHERE ga.id_pago=p.id_pago)
     AND (q.id_venta=b."idVenta" OR p.id_reserva=coalesce(q.id_reserva,q.reserva_venta)))
    OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=coalesce(q.id_reserva,q.reserva_venta))
  )
 ) li ON true
 UNION ALL
 SELECT NULL::bigint,m.codigo,m.fecha_movimiento,m.fecha_confirmacion,m.monto,
 CASE WHEN em.codigo='PENDIENTE' THEN 'REGISTRADO' ELSE em.codigo END,
 'EGRESO'::text,c.codigo,v.codigo,r.codigo,m.numero_operacion,NULL::varchar,NULL::bigint,NULL::varchar,0::numeric,
 nullif(trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)),''),
 ip.nombre,lote.codigo,NULL::varchar,cf.nombre,NULL::text,cf.id_cuenta_financiera,mon.codigo,NULL::bigint,
 'MOVIMIENTO_EGRESO'::text,v.id_venta,NULL::text,NULL::text,'EGRESO:'||m.id_movimiento,'EGR'::text,
 m.codigo,NULL::text,'EGRESO'::text,m.id_movimiento,z.id_solicitud,z.id_evidencia_pago,NULL::text,'[]'::jsonb
 FROM public.fin_movimientos m
 JOIN public.fin_categorias c USING(id_categoria)
 JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero)
 JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero)
 JOIN public.fin_cuentas_financieras cf USING(id_cuenta_financiera)
 JOIN public.cfg_monedas mon USING(id_moneda)
 LEFT JOIN public.crm_anulaciones_regularizacion z ON z.id_movimiento=m.id_movimiento
 LEFT JOIN public.crm_solicitudes_anulacion s ON s.id_solicitud=z.id_solicitud
 LEFT JOIN public.ven_ventas v ON v.id_venta=s.id_venta
 LEFT JOIN public.ven_reservas r ON r.id_reserva=coalesce(s.id_reserva,v.id_reserva)
 LEFT JOIN public.inm_lotes lote ON lote.id_lote=coalesce(v.id_lote,r.id_lote)
 LEFT JOIN public.inm_proyectos ip ON ip.id_proyecto=lote.id_proyecto
 LEFT JOIN LATERAL (SELECT cl.id_persona FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente)
    WHERE vc.id_venta=v.id_venta AND vc.titular ORDER BY vc.id_venta_cliente LIMIT 1) titular ON true
 LEFT JOIN public.core_personas per ON per.id_persona=coalesce(titular.id_persona,r.id_persona)
 WHERE t.codigo='EGRESO'
), presentacion AS (
 SELECT b.*, CASE WHEN b.origen='RECHAZO_VENTA' THEN 'RECHAZADO' WHEN b.estado='ANULADO' AND b.direccion='INGRESO'
   AND b."idPago" IS NOT NULL AND b."fechaConfirmacion" IS NULL
   AND b."estadoVoucher"='RECHAZADO'
   AND NOT EXISTS(SELECT 1 FROM public.fin_movimientos fm
      JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero)
      WHERE fm.id_pago=b."idPago" AND em.codigo='CONFIRMADO')
   THEN 'RECHAZADO' WHEN b.estado='ANULADO' THEN 'SIN_EFECTO'
   ELSE b.estado END AS "estadoPresentacion"
 ,CASE WHEN b.origen='RECHAZO_VENTA' THEN (SELECT r.motivo FROM sgi_finanzas_privado.ventas_rechazos_definitivos_v1 r WHERE r.id_venta=b."idVenta") WHEN b."idVoucher" IS NOT NULL THEN (SELECT v.motivo_rechazo FROM public.pag_vouchers v WHERE v.id_voucher=b."idVoucher") END AS "motivoRechazo"
 FROM base b
), filtrado AS (
 SELECT b.*, (ord.fecha AT TIME ZONE 'America/Lima')::date AS "fechaOrdenDia",ord.fecha AS "fechaOrdenHora"
 FROM presentacion b CROSS JOIN f
 CROSS JOIN LATERAL (SELECT CASE WHEN b."estadoPresentacion"='RECHAZADO' THEN coalesce((SELECT v.fecha_validacion FROM public.pag_vouchers v WHERE v.id_voucher=b."idVoucher"),b."fechaOperacion") ELSE coalesce(b."fechaConfirmacion",b."fechaOperacion") END fecha) ord
 CROSS JOIN LATERAL (SELECT (CASE WHEN b."estadoPresentacion"='RECHAZADO' OR (p_periodo AND b.estado='CONFIRMADO') THEN ord.fecha ELSE b."fechaOperacion" END AT TIME ZONE 'America/Lima')::date dia) d
 WHERE (f.moneda='TODAS' OR b.moneda=f.moneda) AND (p_direccion='TODOS' OR b.direccion=p_direccion) AND (p_metodo='TODOS' OR b."codigoMetodo"=p_metodo) AND (p_cuenta IS NULL OR b."idCuentaReceptora"=p_cuenta)
 AND (f.concepto='TODOS' OR b.concepto=f.concepto OR (f.concepto='PREPAGOS' AND b.concepto IN ('AMORTIZACION_CUOTA','AMORTIZACION_PLAZO','LIQUIDACION_ANTICIPADA')) OR (f.concepto='RECHAZOS_VENTA' AND b.origen='RECHAZO_VENTA'))
 AND (f.estado='TODOS' OR b.estado=f.estado OR b."estadoPresentacion"=f.estado OR b."situacionLiquidacion"=f.estado)
 AND (f.desde IS NULL OR d.dia>=f.desde)
 AND (f.hasta IS NULL OR d.dia<=f.hasta)
 AND (f.proyecto='' OR b.proyecto=f.proyecto)
 AND (f.texto='' OR strpos(lower(concat_ws(' ',b.codigo,b.referencia,b.venta,b.reserva,b.comprobante,b.cliente,b.lote,b.proyecto,b."codigoVisible",b."comprobanteVisible",CASE WHEN b."idSolicitud" IS NOT NULL THEN 'ANU-'||lpad(b."idSolicitud"::text,6,'0') END)),lower(f.texto))>0)
), confirmados AS (
 SELECT * FROM filtrado WHERE p_periodo AND estado='CONFIRMADO'
), fuentes AS (
 SELECT CASE WHEN concepto='DEVOLUCION_ANULACION' THEN 'Anulaciones'
 WHEN concepto IN ('COMISION_ASESOR','COMISION_ASESORES','PAGO_COMISION_ASESOR','EGRESO_COMISION_ASESOR') THEN 'Comisiones a asesores'
 WHEN concepto IN ('SUELDO_ASESOR','SUELDO_ASESORES','PAGO_SUELDO_ASESOR','EGRESO_SUELDO_ASESOR') THEN 'Sueldos de asesores'
 ELSE 'Otros egresos' END nombre,monto FROM confirmados WHERE direccion='EGRESO'
), pagos_grafico AS (
 SELECT "idPago",max(monto) monto,moneda FROM confirmados WHERE direccion='INGRESO' AND "idPago" IS NOT NULL GROUP BY "idPago",moneda
), cuentas_registradas AS (
 SELECT pg."idPago",cf.nombre::text nombre,m.monto
 FROM pagos_grafico pg JOIN public.fin_movimientos m ON m.id_pago=pg."idPago"
 JOIN public.fin_categorias c ON c.id_categoria=m.id_categoria
 JOIN public.cfg_tipos_movimiento_financiero t ON t.id_tipo_movimiento_financiero=c.id_tipo_movimiento_financiero
 JOIN public.cfg_estados_movimiento_financiero e ON e.id_estado_movimiento_financiero=m.id_estado_movimiento_financiero
 JOIN public.fin_cuentas_financieras cf ON cf.id_cuenta_financiera=m.id_cuenta_financiera
 JOIN public.cfg_monedas mon ON mon.id_moneda=cf.id_moneda
 WHERE t.codigo='INGRESO' AND e.codigo='CONFIRMADO' AND mon.codigo=pg.moneda
), cuentas_ingreso AS (
 SELECT nombre,monto FROM cuentas_registradas
 UNION ALL SELECT 'Pendiente de conciliación',pg.monto-coalesce(r.monto,0)
 FROM pagos_grafico pg LEFT JOIN (SELECT "idPago",sum(monto) monto FROM cuentas_registradas GROUP BY "idPago") r USING("idPago")
 WHERE pg.monto>coalesce(r.monto,0)
), desglose AS (
 SELECT 'ingresosProyecto' grupo,coalesce(proyecto,'Sin proyecto identificado') nombre,monto FROM confirmados WHERE direccion='INGRESO'
 UNION ALL SELECT 'ventasProyecto',coalesce(proyecto,'Sin proyecto identificado'),monto FROM confirmados WHERE direccion='INGRESO' AND concepto<>'SEPARACION' AND "idVenta" IS NOT NULL
 UNION ALL SELECT 'separacionesProyecto',coalesce(proyecto,'Sin proyecto identificado'),monto FROM confirmados WHERE direccion='INGRESO' AND concepto='SEPARACION'
 UNION ALL SELECT 'ingresosCuenta',nombre,monto FROM cuentas_ingreso
 UNION ALL SELECT 'egresosFuente',nombre,monto FROM fuentes
 UNION ALL SELECT 'egresosFuente',nombre,0::numeric FROM (VALUES ('Anulaciones'),('Comisiones a asesores'),('Sueldos de asesores')) v(nombre)
 UNION ALL SELECT 'egresosCuenta',coalesce("cuentaReceptora",'Sin cuenta identificada'),monto FROM confirmados WHERE direccion='EGRESO'
), resumen AS (
 SELECT count(*) total,coalesce(sum(monto) FILTER(WHERE estado='CONFIRMADO' AND direccion='INGRESO'),0) confirmado,
 coalesce(sum(monto) FILTER(WHERE estado='REGISTRADO' AND direccion='INGRESO'),0) registrado,
 coalesce(sum(monto) FILTER(WHERE estado='ANULADO' AND direccion='INGRESO'),0) anulado,
 coalesce(sum(monto) FILTER(WHERE "estadoPresentacion"='RECHAZADO' AND direccion='INGRESO'),0) rechazado,
 coalesce(sum(monto) FILTER(WHERE estado='CONFIRMADO' AND direccion='EGRESO'),0) egresos,
 coalesce(sum(monto) FILTER(WHERE estado='REGISTRADO' AND direccion='EGRESO'),0) egresos_pendientes,
 coalesce(sum(monto) FILTER(WHERE estado='ANULADO' AND direccion='EGRESO'),0) egresos_anulados,
 coalesce(sum("montoAplicado") FILTER(WHERE estado='CONFIRMADO'),0) aplicado,
 coalesce(sum(greatest(monto-"montoAplicado",0)) FILTER(WHERE estado='CONFIRMADO' AND "idPlanPago" IS NOT NULL),0) sin_imputar FROM filtrado
), pagina AS (
 SELECT * FROM filtrado ORDER BY "fechaOrdenDia" DESC NULLS LAST,"fechaOrdenHora" DESC NULLS LAST,"claveFila" DESC
 LIMIT (SELECT tamano FROM f) OFFSET (SELECT (pagina-1)*tamano FROM f)
)
SELECT jsonb_build_object('pagina',f.pagina,'tamano',f.tamano,'total',s.total,
 'paginas',greatest(1,ceil(s.total::numeric/f.tamano)::int),
 'items',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY p."fechaOrdenDia" DESC NULLS LAST,p."fechaOrdenHora" DESC NULLS LAST,p."claveFila" DESC) FROM pagina p),'[]'::jsonb),
 'resumen',CASE WHEN f.moneda='TODAS' THEN NULL ELSE jsonb_build_object('confirmado',s.confirmado,'registrado',s.registrado,'anulado',s.anulado,'rechazado',s.rechazado,
 'aplicado',s.aplicado,'confirmadoSinImputarFinanciamiento',s.sin_imputar,'egresos',s.egresos,'egresosPendientes',s.egresos_pendientes,'egresosAnulados',s.egresos_anulados,'neto',s.confirmado-s.egresos) END,
 'categorias',CASE WHEN f.moneda='TODAS' THEN '[]'::jsonb ELSE coalesce((SELECT jsonb_agg(to_jsonb(q) ORDER BY q.direccion,q.concepto) FROM (SELECT direccion,concepto,sum(monto) monto FROM filtrado WHERE estado='CONFIRMADO' GROUP BY direccion,concepto) q),'[]'::jsonb) END,
 'graficos',CASE WHEN NOT p_periodo THEN '[]'::jsonb ELSE coalesce((SELECT jsonb_agg(to_jsonb(g) ORDER BY g.grupo,g.monto DESC,g.nombre) FROM (SELECT grupo,nombre,sum(monto) monto FROM desglose GROUP BY grupo,nombre) g),'[]'::jsonb) END,
 'conceptosEgreso',coalesce((SELECT jsonb_agg(jsonb_build_object('codigo',c.codigo,'nombre',c.nombre) ORDER BY c.nombre) FROM public.fin_categorias c JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero) WHERE t.codigo='EGRESO'),'[]'::jsonb),
 'cuentasFiltro',sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),'proyectos',coalesce((SELECT jsonb_agg(nombre ORDER BY nombre) FROM (SELECT DISTINCT proyecto AS nombre FROM base WHERE proyecto IS NOT NULL) q),'[]'::jsonb),
 'monedas',coalesce((SELECT jsonb_agg(codigo ORDER BY codigo) FROM public.cfg_monedas WHERE activo),'[]'::jsonb),
 'meses',CASE WHEN NOT p_periodo THEN '[]'::jsonb ELSE coalesce((
 SELECT jsonb_agg(jsonb_build_object('mes',to_char(g.inicio,CASE WHEN p_hasta-p_desde<=62 THEN 'DD/MM/YYYY' WHEN p_hasta-p_desde<=730 THEN 'MM/YYYY' ELSE 'YYYY' END),
 'confirmado',coalesce((SELECT sum(b.monto) FROM filtrado b WHERE b.estado='CONFIRMADO' AND b.direccion='INGRESO'
 AND (coalesce(b."fechaConfirmacion",b."fechaOperacion") AT TIME ZONE 'America/Lima')>=g.inicio
 AND (coalesce(b."fechaConfirmacion",b."fechaOperacion") AT TIME ZONE 'America/Lima')<g.inicio+paso.intervalo),0),
 'egresos',coalesce((SELECT sum(b.monto) FROM filtrado b WHERE b.estado='CONFIRMADO' AND b.direccion='EGRESO'
 AND (coalesce(b."fechaConfirmacion",b."fechaOperacion") AT TIME ZONE 'America/Lima')>=g.inicio
 AND (coalesce(b."fechaConfirmacion",b."fechaOperacion") AT TIME ZONE 'America/Lima')<g.inicio+paso.intervalo),0)) ORDER BY g.inicio)
 FROM (SELECT CASE WHEN p_hasta-p_desde<=62 THEN interval '1 day' WHEN p_hasta-p_desde<=730 THEN interval '1 month' ELSE interval '1 year' END intervalo,
 CASE WHEN p_hasta-p_desde<=62 THEN p_desde::timestamp WHEN p_hasta-p_desde<=730 THEN date_trunc('month',p_desde::timestamp) ELSE date_trunc('year',p_desde::timestamp) END inicio) paso
 CROSS JOIN LATERAL generate_series(paso.inicio,p_hasta::timestamp,paso.intervalo) g(inicio)
 ),'[]'::jsonb) END
 ) INTO v_resultado FROM f CROSS JOIN resumen s;
 RETURN v_resultado;
END;
$function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(p_venta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE p public.pag_planes_pago%ROWTYPE; estado text;
 inicial numeric; por_imputar numeric; extraordinario numeric; devengo numeric;
 cuotas jsonb; historial jsonb; saldo numeric; vencido numeric; parcial boolean;
 saldo_capital numeric; intereses numeric; ahorro numeric; corte date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 SELECT * INTO p FROM public.pag_planes_pago WHERE id_venta=p_venta AND es_vigente;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Venta sin plan vigente.'; END IF;
 SELECT codigo INTO estado FROM public.cfg_estados_plan_pago WHERE id_estado_plan_pago=p.id_estado_plan_pago;
 -- La inicial y los prepagos pertenecen a toda la venta, no exclusivamente al plan actual.
 SELECT coalesce(sum(a.monto_aplicado) FILTER(WHERE t.codigo='INICIAL' AND a.id_cuota IS NULL),0),
 coalesce(sum(a.monto_aplicado) FILTER(WHERE t.codigo='AMORTIZACION_CAPITAL'),0),
 coalesce(sum(a.monto_aplicado) FILTER(WHERE t.codigo='INTERES_DEVENGADO'),0)
 INTO inicial,extraordinario,devengo
 FROM public.pag_aplicaciones_pago a JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago)
 JOIN public.pag_pagos pg ON pg.id_pago=a.id_pago AND pg.id_plan_pago=a.id_plan_pago
 JOIN public.cfg_estados_pago e ON e.id_estado_pago=pg.id_estado_pago AND e.codigo='CONFIRMADO'
 JOIN public.pag_planes_pago pp ON pp.id_plan_pago=a.id_plan_pago AND pp.id_venta=pg.id_venta
 WHERE pg.id_venta=p_venta AND a.activo;
 SELECT coalesce(sum(greatest(0,pg.monto-coalesce(ap.total,0))),0) INTO por_imputar
 FROM public.pag_pagos pg JOIN public.cfg_estados_pago e USING(id_estado_pago)
 LEFT JOIN LATERAL (SELECT sum(a.monto_aplicado) total FROM public.pag_aplicaciones_pago a
 WHERE a.id_pago=pg.id_pago AND a.activo) ap ON true
 WHERE pg.id_venta=p_venta AND pg.id_plan_pago IS NOT NULL AND e.codigo='CONFIRMADO';
 -- El saldo contable bruto de una cuota sustituida NO significa pago; el saldo exigible es cero.
 WITH datos AS (
 SELECT c.id_cuota,c.numero_cuota,c.fecha_vencimiento,c.monto_capital,c.monto_interes,c.monto_cuota,
 ec.codigo estado_cuota,public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) bruto
 FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota)
 WHERE c.id_plan_pago=p.id_plan_pago
 ), oblig AS (
 SELECT d.*,CASE WHEN estado IN ('ACTIVO','COMPLETADO') AND d.estado_cuota NOT IN ('ANULADA','SUSTITUIDA')
 THEN d.bruto ELSE 0 END exigible FROM datos d
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('idCuota',id_cuota,'numero',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(id_cuota),'vencimiento',fecha_vencimiento,
 'capital',monto_capital,'interes',monto_interes,'importe',monto_cuota,'estadoRegistrado',estado_cuota,
 'abonadoConfirmado',monto_cuota-bruto,'saldoBruto',bruto,'saldoExigible',exigible) ORDER BY numero_cuota),'[]'::jsonb),
 coalesce(sum(exigible),0),coalesce(sum(exigible) FILTER(WHERE fecha_vencimiento<corte),0),
 coalesce(bool_or(exigible>0 AND exigible<monto_cuota),false),
 coalesce(sum(monto_capital) FILTER(WHERE exigible=monto_cuota AND exigible>0),0),
 coalesce(sum(monto_interes) FILTER(WHERE exigible=monto_cuota AND exigible>0),0)
 INTO cuotas,saldo,vencido,parcial,saldo_capital,intereses FROM oblig;
 -- Sin regla aprobada para descomponer pagos parciales no inventar capital/interes.
 IF parcial OR estado NOT IN ('ACTIVO','COMPLETADO') THEN saldo_capital:=NULL; intereses:=NULL; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('idPlan',pp.id_plan_pago,'version',pp.numero_version,
 'vigente',pp.es_vigente,'estado',ep.codigo,'capitalContractual',pp.capital_financiado,
 'capitalApertura',coalesce(pp.capital_apertura_prepago,pp.capital_financiado),
 'interesPlan',pp.monto_interes_total,'totalPlan',pp.monto_total_financiado,'fechaCierre',pp.fecha_cierre,
 'motivoCierre',pp.motivo_cierre,'fechaAplicacion',CASE WHEN pp.numero_version=1 THEN NULL ELSE (SELECT (e.creado_en AT TIME ZONE 'America/Lima')::date FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 e WHERE e.id_plan_nuevo=pp.id_plan_pago ORDER BY e.creado_en DESC LIMIT 1) END,
 'cuotas',coalesce((SELECT jsonb_agg(jsonb_build_object('numero',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(c.id_cuota),'vencimiento',c.fecha_vencimiento,'capital',c.monto_capital,'interes',c.monto_interes,'importe',c.monto_cuota,'estadoRegistrado',ec.codigo,'abonadoConfirmado',c.monto_cuota-public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)) ORDER BY c.numero_cuota)
 FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota) WHERE c.id_plan_pago=pp.id_plan_pago),'[]'::jsonb)) ORDER BY pp.numero_version),'[]'::jsonb)
 INTO historial FROM public.pag_planes_pago pp JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
 WHERE pp.id_venta=p_venta;
 SELECT coalesce(sum(e.ahorro_intereses),0) INTO ahorro
 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 e
 JOIN sgi_finanzas_privado.pag_solicitudes_prepago_v1 a USING(id_solicitud)
 JOIN public.pag_pagos pg ON pg.id_pago=e.id_pago
 JOIN public.cfg_estados_pago st ON st.id_estado_pago=pg.id_estado_pago AND st.codigo='CONFIRMADO'
 WHERE a.id_venta=p_venta AND a.estado='APLICADA';
 RETURN jsonb_build_object('idVenta',p_venta,'idPlan',p.id_plan_pago,'estadoPlan',estado,'version',p.numero_version,
 'capitalContractual',p.capital_financiado,'capitalApertura',coalesce(p.capital_apertura_prepago,p.capital_financiado),
 'capitalPendiente',saldo_capital,'interesesPendientes',intereses,'saldoExigible',saldo,'saldoVencido',vencido,
 'inicialPactada',p.monto_inicial,'inicialConfirmadaHistorica',inicial,
 'inicialPorConciliar',greatest(0,p.monto_inicial-inicial),'reservaAplicada',p.monto_reserva_aplicada,
 'pagosConfirmadosSinAplicar',por_imputar,'capitalExtraordinarioConfirmado',extraordinario,
 'interesDevengadoConfirmado',devengo,'ahorroIntereses',ahorro,'cuotasParciales',parcial,
 'cuotas',cuotas,'versiones',historial,'fechaCorte',corte);
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_ventas_cobros_filtros_v3(p_actor bigint, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20, p_proyecto bigint DEFAULT NULL::bigint, p_tipo character varying DEFAULT 'TODOS'::character varying, p_metodo character varying DEFAULT 'TODOS'::character varying, p_desde date DEFAULT NULL::date, p_hasta date DEFAULT NULL::date, p_cuenta bigint DEFAULT NULL::bigint, p_vista text DEFAULT 'TODOS'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_busqueda text:=lower(btrim(coalesce(p_busqueda,'')));
 v_resultado jsonb;
BEGIN
 IF p_actor IS NULL OR p_actor<=0 OR NOT coalesce(
   public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false
 ) THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view para consultar cobros pendientes.'; END IF;
 IF length(v_busqueda)>120 OR p_pagina IS NULL OR p_pagina<1 OR p_pagina>10000
   OR p_tamano IS NULL OR p_tamano<1 OR p_tamano>100
 OR p_vista IS NULL OR p_vista NOT IN ('TODOS','PENDIENTES','CONCILIADAS','RECHAZADAS')
 OR (p_proyecto IS NOT NULL AND p_proyecto<=0) OR p_tipo IS NULL OR p_tipo NOT IN('TODOS','INICIAL','CONTADO')
 OR p_metodo IS NULL OR (p_metodo<>'TODOS' AND NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE codigo=p_metodo)) OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta)
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de cobros pendientes inválidos.'; END IF;

 WITH base AS (
  SELECT
    v.id_venta AS "idVenta",
    v.codigo::text AS "codigoVenta",
    v.fecha_venta AS "fechaVenta",
    l.codigo::text AS "codigoLote",
    ip.nombre::text AS "proyecto",
    nullif(btrim(concat_ws(' ',cp.nombres,cp.apellido_paterno,cp.apellido_materno)),'')::text AS "comprador",
    m.tipo_abono::text AS "tipoAbono",
    mp.nombre::text AS "metodoPago", m.id_cuenta_declarada AS "idCuentaDeclarada",sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(m.id_cuenta_declarada) AS "cuentaReceptora",
    m.numero_operacion::text AS "numeroOperacion",
    (SELECT c.fecha_operacion::text FROM sgi_finanzas_privado.fin_iniciales_declaradas_venta_v2 x JOIN public.pag_cargas_voucher_inicial_v1 c USING(id_carga) WHERE x.id_venta=v.id_venta ORDER BY c.fecha_creacion DESC LIMIT 1) AS "fechaOperacionDeclarada",
    f.estado AS "estadoFinanciero", rech.motivo AS "motivoRechazo", rech.fecha AS "fechaRechazo",
    (EXISTS(SELECT 1 FROM sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 s JOIN public.ven_ventas_comprobantes co ON co.id_comprobante=s.id_comprobante_resultado WHERE s.id_venta=v.id_venta AND s.finalizado_en IS NOT NULL AND co.estado_revision='PENDIENTE') AND NOT EXISTS(SELECT 1 FROM sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(v.id_venta))) AS "subsanado",
    m.monto_pendiente_revision AS "montoOriginal",
    CASE WHEN f.estado IN ('CONCILIADA','RECHAZADA') THEN 0 ELSE greatest(0,m.monto_pendiente_revision-COALESCE((
      SELECT sum(d.monto) FROM public.fin_ventas_desglose_comprobantes_v1 d
      WHERE d.id_venta=v.id_venta AND d.estado='CONCILIADO'
    ),0)) END AS "montoPendiente",
    COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'idDesglose',d.id_desglose,'idComprobante',d.id_comprobante,
        'monto',d.monto,'numeroOperacion',d.numero_operacion,
        'estado',d.estado,'motivo',d.motivo,
        'idPago',d.id_pago,'idMovimiento',d.id_movimiento,
        'fechaRevision',d.fecha_revision
      ) ORDER BY d.id_desglose)
      FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=v.id_venta
    ),'[]'::jsonb) AS "desgloses",
    (SELECT COUNT(*)::int FROM public.fin_ventas_desglose_comprobantes_v1 d
      WHERE d.id_venta=v.id_venta AND d.estado='CONCILIADO') AS "comprobantesConciliados",
    (SELECT COUNT(*)::int FROM public.fin_ventas_desglose_comprobantes_v1 d
      WHERE d.id_venta=v.id_venta AND d.estado='APROBADO') AS "comprobantesAprobados",
    m.estado_revision::text AS "estadoRevision",
    EXISTS(SELECT 1 FROM sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(v.id_venta)) AS "subsanacionPendiente",
    COALESCE((SELECT jsonb_agg(o.id_comprobante) FROM sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(v.id_venta) o WHERE o.id_comprobante IS NOT NULL),'[]'::jsonb) AS "comprobantesObservados",
    (SELECT MIN(co.id_comprobante) FROM public.ven_ventas_comprobantes co
      WHERE co.id_venta=v.id_venta) AS "idComprobante",
    CASE WHEN ob.motivo IS NOT NULL THEN 'OBSERVADO' ELSE (SELECT rev.decision FROM public.fin_revisiones_comprobantes_venta_v1 rev WHERE rev.id_venta=v.id_venta ORDER BY rev.id_revision DESC LIMIT 1)::text END AS "ultimaDecision",
    coalesce(ob.motivo,(SELECT LEFT(rev.motivo,250) FROM public.fin_revisiones_comprobantes_venta_v1 rev WHERE rev.id_venta=v.id_venta ORDER BY rev.id_revision DESC LIMIT 1)::text) AS "observacion",
    ev.codigo::text AS "estadoVenta",
    con.codigo::text AS "codigoContrato",
    con.estado::text AS "estadoContrato",
    COALESCE((SELECT count(*) FROM public.ven_ventas_comprobantes co
      WHERE co.id_venta=v.id_venta),0)::integer AS "comprobantes",
    COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'idComprobante',c.id_comprobante,'nombreArchivo',c.nombre_archivo,
        'estadoRevision',c.estado_revision,'tipoMime',c.tipo_mime,
        'tamanioBytes',c.tamanio_bytes) ORDER BY c.id_comprobante)
      FROM public.ven_ventas_comprobantes c WHERE c.id_venta=v.id_venta
    ),'[]'::jsonb) AS "archivos"
  FROM public.ven_ventas_medios_pago m
  JOIN public.ven_ventas v ON v.id_venta=m.id_venta
  JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
  JOIN public.inm_lotes l ON l.id_lote=v.id_lote
  JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
  JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=m.id_metodo_pago
  LEFT JOIN LATERAL (
    SELECT ct.codigo, ec.codigo AS estado
    FROM public.ven_contratos ct
    JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=ct.id_estado_contrato
    WHERE ct.id_venta=v.id_venta
    ORDER BY ct.id_contrato DESC LIMIT 1
  ) con ON true
  LEFT JOIN public.ven_ventas_clientes vc ON vc.id_venta=v.id_venta AND vc.titular
  LEFT JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
  LEFT JOIN public.core_personas cp ON cp.id_persona=cl.id_persona
  LEFT JOIN LATERAL (SELECT o.motivo FROM sgi_finanzas_privado.venta_observaciones_v1 o WHERE o.id_venta=v.id_venta AND o.observado_en IS NOT NULL AND o.id_comprobante IS NULL AND o.id_desglose IS NULL ORDER BY o.observado_en DESC,o.id_observacion LIMIT 1) ob ON NOT EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes cc WHERE cc.id_venta=v.id_venta)
  LEFT JOIN sgi_finanzas_privado.ventas_rechazos_definitivos_v1 rech ON rech.id_venta=v.id_venta
  CROSS JOIN LATERAL (SELECT CASE WHEN rech.id_venta IS NOT NULL THEN 'RECHAZADA'
    WHEN EXISTS(SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 rv JOIN public.pag_pagos p ON p.id_pago=rv.id_pago JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE rv.id_venta=v.id_venta AND rv.id_movimiento IS NOT NULL AND ep.codigo='CONFIRMADO')
      OR (EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=v.id_venta)
      AND NOT EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=v.id_venta AND d.estado<>'CONCILIADO'))
    THEN 'CONCILIADA' ELSE 'PENDIENTE' END estado) f
  WHERE (f.estado IN ('CONCILIADA','RECHAZADA') OR (m.estado_revision IN ('PENDIENTE','APROBADO') AND sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(v.id_venta) AND m.monto_pendiente_revision>0))
    AND (p_vista='TODOS' OR (p_vista='PENDIENTES' AND f.estado='PENDIENTE') OR (p_vista='CONCILIADAS' AND f.estado='CONCILIADA') OR (p_vista='RECHAZADAS' AND f.estado='RECHAZADA'))
    AND (p_proyecto IS NULL OR ip.id_proyecto=p_proyecto)
    AND (p_tipo='TODOS' OR m.tipo_abono=p_tipo)
    AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_cuenta IS NULL OR m.id_cuenta_declarada=p_cuenta)
    AND (p_desde IS NULL OR (v.fecha_venta AT TIME ZONE 'America/Lima')::date>=p_desde)
    AND (p_hasta IS NULL OR (v.fecha_venta AT TIME ZONE 'America/Lima')::date<=p_hasta)
    AND (v_busqueda='' OR lower(v.codigo) LIKE '%'||v_busqueda||'%'
      OR lower(coalesce(con.codigo,'')) LIKE '%'||v_busqueda||'%'
      OR lower(l.codigo) LIKE '%'||v_busqueda||'%'
      OR lower(ip.nombre) LIKE '%'||v_busqueda||'%'
      OR lower(concat_ws(' ',cp.nombres,cp.apellido_paterno,cp.apellido_materno))
         LIKE '%'||v_busqueda||'%')
 ),
 pagina AS (
   SELECT * FROM base ORDER BY "idVenta" DESC
   LIMIT p_tamano OFFSET ((p_pagina-1)*p_tamano)
 )
 SELECT jsonb_build_object(
   'cuentasFiltro',sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),'proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre,pr.id_proyecto),'[]'::jsonb) FROM public.inm_proyectos pr),
   'total',(SELECT count(*) FROM base),
   'montoPendiente',(SELECT coalesce(sum("montoPendiente"),0) FROM base),
   'porVerificar',(SELECT count(*) FROM base WHERE "estadoFinanciero"='PENDIENTE' AND "estadoRevision"='PENDIENTE'),
   'porConciliar',(SELECT count(*) FROM base WHERE "estadoFinanciero"='PENDIENTE' AND ("estadoRevision"='APROBADO' OR "comprobantesAprobados">0)),
   'pagina',p_pagina,
   'tamano',p_tamano,
   'paginas',greatest(1,ceil((SELECT count(*) FROM base)::numeric/p_tamano)::int),
   'items',(SELECT coalesce(jsonb_agg(to_jsonb(pg) ORDER BY pg."idVenta" DESC),'[]'::jsonb) FROM pagina pg),
   'requiereAprobacionYConciliacion',true
 ) INTO v_resultado;
 RETURN v_resultado;
END $function$;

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
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_ventas_cobros_filtros_v3(bigint,varchar,integer,integer,bigint,varchar,varchar,date,date,bigint,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_ventas_cobros_filtros_v3(bigint,varchar,integer,integer,bigint,varchar,varchar,date,date,bigint,text) TO sigi_app_user,sgi_backend_user;
COMMIT;
