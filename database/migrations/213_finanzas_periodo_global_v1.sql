-- 213: período global independiente, orden cronológico y consulta de todas las monedas sin agregarlas.
BEGIN;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_historial_financiero_v2(p_actor bigint, p_busqueda text, p_concepto text, p_estado text, p_desde date, p_hasta date, p_proyecto text, p_moneda text, p_pagina integer, p_tamano integer, p_metodo text DEFAULT 'TODOS'::text, p_cuenta bigint DEFAULT NULL::bigint, p_direccion text DEFAULT 'TODOS'::text, p_periodo boolean DEFAULT false)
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
 OR p_estado IS NULL OR p_estado NOT IN ('TODOS','CONFIRMADO','REGISTRADO','ANULADO','DEVUELTO','DEVUELTO_PARCIAL','RETENIDO','LIQUIDACION_ASOCIADA')
 OR p_moneda IS NULL OR (p_moneda <> 'TODAS' AND p_moneda !~ '^[A-Z]{3}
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
 SELECT NULL::bigint AS "idPago", v.codigo, m.fecha_registro AS "fechaOperacion",
 NULL::timestamptz AS "fechaConfirmacion", saldo.monto, 'REGISTRADO' AS estado,
 'VENTA' AS tipo,m.tipo_abono AS concepto,v.codigo AS venta,NULL::varchar AS reserva,
 m.numero_operacion AS referencia,NULL::varchar AS comprobante,NULL::bigint AS "idVoucher",
 NULL::varchar AS "estadoVoucher",0::numeric AS "montoAplicado",
 nullif(trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)),'') AS cliente,
 ip.nombre AS proyecto,l.codigo AS lote,mp.nombre AS "metodoPago",sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(m.id_cuenta_declarada) AS "cuentaReceptora",mp.codigo::text AS "codigoMetodo",m.id_cuenta_declarada AS "idCuentaReceptora",
 mon.codigo AS moneda,NULL::bigint AS "idPlanPago",'DECLARADO_VENTA'::text AS origen,v.id_venta AS "idVenta",NULL::text AS "anioPago",NULL::text AS "anioVoucher"
 FROM public.ven_ventas_medios_pago m
 JOIN public.ven_ventas v ON v.id_venta=m.id_venta
 JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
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
 WHERE m.estado_revision IN ('PENDIENTE','APROBADO') AND ev.codigo<>'ANULADA'
 AND ((m.tipo_abono='INICIAL' AND mv.codigo='FINANCIADA') OR (m.tipo_abono='CONTADO' AND mv.codigo='CONTADO'))
 AND saldo.monto>0
 AND NOT EXISTS(SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 rv WHERE rv.id_venta=v.id_venta AND rv.id_pago IS NOT NULL)

), origenes AS (
 SELECT pg.*, 'PAGO:'||pg."idPago" AS "claveFila" FROM pagos pg
 UNION ALL
 SELECT d.*, 'DECLARADO:'||d."idVenta" AS "claveFila" FROM declarados d
), codificados AS (
 SELECT o.*,CASE o.concepto WHEN 'SEPARACION' THEN 'SEP' WHEN 'INICIAL' THEN 'INI'
 WHEN 'CUOTA' THEN 'CUO' WHEN 'CONTADO' THEN 'CON' ELSE 'OTR' END AS prefijo
 FROM origenes o
), base_cobros AS (
 SELECT c.*,
 CASE WHEN c."idPago" IS NOT NULL THEN 'PAG-'||c.prefijo||'-'||c."anioPago"||'-'||
 lpad(c."idPago"::text,greatest(6,length(c."idPago"::text)),'0') END AS "codigoVisible",
 CASE WHEN c."idVoucher" IS NOT NULL THEN 'VOU-'||c.prefijo||'-'||c."anioVoucher"||'-'||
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
), filtrado AS (
 SELECT b.*, (b."fechaOperacion" AT TIME ZONE 'America/Lima')::date AS "fechaOrdenDia",
 coalesce(b."fechaConfirmacion",b."fechaOperacion") AS "fechaOrdenHora"
 FROM base b CROSS JOIN f
 CROSS JOIN LATERAL (SELECT (CASE WHEN p_periodo AND b.estado='CONFIRMADO' THEN coalesce(b."fechaConfirmacion",b."fechaOperacion") ELSE b."fechaOperacion" END AT TIME ZONE 'America/Lima')::date dia) d
 WHERE (f.moneda='TODAS' OR b.moneda=f.moneda) AND (p_direccion='TODOS' OR b.direccion=p_direccion) AND (p_metodo='TODOS' OR b."codigoMetodo"=p_metodo) AND (p_cuenta IS NULL OR b."idCuentaReceptora"=p_cuenta)
 AND (f.concepto='TODOS' OR b.concepto=f.concepto)
 AND (f.estado='TODOS' OR b.estado=f.estado OR b."situacionLiquidacion"=f.estado)
 AND (f.desde IS NULL OR d.dia>=f.desde)
 AND (f.hasta IS NULL OR d.dia<=f.hasta)
 AND (f.proyecto='' OR b.proyecto=f.proyecto)
 AND (f.texto='' OR strpos(lower(concat_ws(' ',b.codigo,b.referencia,b.venta,b.reserva,b.comprobante,b.cliente,b.lote,b.proyecto,b."codigoVisible",b."comprobanteVisible",CASE WHEN b."idSolicitud" IS NOT NULL THEN 'ANU-'||lpad(b."idSolicitud"::text,6,'0') END)),lower(f.texto))>0)
), resumen AS (
 SELECT count(*) total,coalesce(sum(monto) FILTER(WHERE estado='CONFIRMADO' AND direccion='INGRESO'),0) confirmado,
 coalesce(sum(monto) FILTER(WHERE estado='REGISTRADO' AND direccion='INGRESO'),0) registrado,
 coalesce(sum(monto) FILTER(WHERE estado='ANULADO' AND direccion='INGRESO'),0) anulado,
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
 'resumen',CASE WHEN f.moneda='TODAS' THEN NULL ELSE jsonb_build_object('confirmado',s.confirmado,'registrado',s.registrado,'anulado',s.anulado,
 'aplicado',s.aplicado,'confirmadoSinImputarFinanciamiento',s.sin_imputar,'egresos',s.egresos,'egresosPendientes',s.egresos_pendientes,'egresosAnulados',s.egresos_anulados,'neto',s.confirmado-s.egresos) END,
 'categorias',CASE WHEN f.moneda='TODAS' THEN '[]'::jsonb ELSE coalesce((SELECT jsonb_agg(to_jsonb(q) ORDER BY q.direccion,q.concepto) FROM (SELECT direccion,concepto,sum(monto) monto FROM filtrado WHERE estado='CONFIRMADO' GROUP BY direccion,concepto) q),'[]'::jsonb) END,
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

REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_historial_financiero_v2(bigint,text,text,text,date,date,text,text,integer,integer,text,bigint,text,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_historial_financiero_v2(bigint,text,text,text,date,date,text,text,integer,integer,text,bigint,text,boolean) TO sgi_backend_user,sigi_app_user;
COMMIT;
)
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
 SELECT NULL::bigint AS "idPago", v.codigo, m.fecha_registro AS "fechaOperacion",
 NULL::timestamptz AS "fechaConfirmacion", saldo.monto, 'REGISTRADO' AS estado,
 'VENTA' AS tipo,m.tipo_abono AS concepto,v.codigo AS venta,NULL::varchar AS reserva,
 m.numero_operacion AS referencia,NULL::varchar AS comprobante,NULL::bigint AS "idVoucher",
 NULL::varchar AS "estadoVoucher",0::numeric AS "montoAplicado",
 nullif(trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)),'') AS cliente,
 ip.nombre AS proyecto,l.codigo AS lote,mp.nombre AS "metodoPago",sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(m.id_cuenta_declarada) AS "cuentaReceptora",mp.codigo::text AS "codigoMetodo",m.id_cuenta_declarada AS "idCuentaReceptora",
 mon.codigo AS moneda,NULL::bigint AS "idPlanPago",'DECLARADO_VENTA'::text AS origen,v.id_venta AS "idVenta",NULL::text AS "anioPago",NULL::text AS "anioVoucher"
 FROM public.ven_ventas_medios_pago m
 JOIN public.ven_ventas v ON v.id_venta=m.id_venta
 JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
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
 WHERE m.estado_revision IN ('PENDIENTE','APROBADO') AND ev.codigo<>'ANULADA'
 AND ((m.tipo_abono='INICIAL' AND mv.codigo='FINANCIADA') OR (m.tipo_abono='CONTADO' AND mv.codigo='CONTADO'))
 AND saldo.monto>0
 AND NOT EXISTS(SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 rv WHERE rv.id_venta=v.id_venta AND rv.id_pago IS NOT NULL)

), origenes AS (
 SELECT pg.*, 'PAGO:'||pg."idPago" AS "claveFila" FROM pagos pg
 UNION ALL
 SELECT d.*, 'DECLARADO:'||d."idVenta" AS "claveFila" FROM declarados d
), codificados AS (
 SELECT o.*,CASE o.concepto WHEN 'SEPARACION' THEN 'SEP' WHEN 'INICIAL' THEN 'INI'
 WHEN 'CUOTA' THEN 'CUO' WHEN 'CONTADO' THEN 'CON' ELSE 'OTR' END AS prefijo
 FROM origenes o
), base_cobros AS (
 SELECT c.*,
 CASE WHEN c."idPago" IS NOT NULL THEN 'PAG-'||c.prefijo||'-'||c."anioPago"||'-'||
 lpad(c."idPago"::text,greatest(6,length(c."idPago"::text)),'0') END AS "codigoVisible",
 CASE WHEN c."idVoucher" IS NOT NULL THEN 'VOU-'||c.prefijo||'-'||c."anioVoucher"||'-'||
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
), filtrado AS (
 SELECT b.* FROM base b CROSS JOIN f WHERE b.moneda=f.moneda AND (p_direccion='TODOS' OR b.direccion=p_direccion) AND (p_metodo='TODOS' OR b."codigoMetodo"=p_metodo) AND (p_cuenta IS NULL OR b."idCuentaReceptora"=p_cuenta)
 AND (f.concepto='TODOS' OR b.concepto=f.concepto)
 AND (f.estado='TODOS' OR b.estado=f.estado OR b."situacionLiquidacion"=f.estado)
 AND (f.desde IS NULL OR (b."fechaOperacion" AT TIME ZONE 'America/Lima')::date>=f.desde)
 AND (f.hasta IS NULL OR (b."fechaOperacion" AT TIME ZONE 'America/Lima')::date<=f.hasta)
 AND (f.proyecto='' OR b.proyecto=f.proyecto)
 AND (f.texto='' OR strpos(lower(concat_ws(' ',b.codigo,b.referencia,b.venta,b.reserva,b.comprobante,b.cliente,b.lote,b.proyecto,b."codigoVisible",b."comprobanteVisible",CASE WHEN b."idSolicitud" IS NOT NULL THEN 'ANU-'||lpad(b."idSolicitud"::text,6,'0') END)),lower(f.texto))>0)
), resumen AS (
 SELECT count(*) total,coalesce(sum(monto) FILTER(WHERE estado='CONFIRMADO' AND direccion='INGRESO'),0) confirmado,
 coalesce(sum(monto) FILTER(WHERE estado='REGISTRADO' AND direccion='INGRESO'),0) registrado,
 coalesce(sum(monto) FILTER(WHERE estado='ANULADO' AND direccion='INGRESO'),0) anulado,
 coalesce(sum(monto) FILTER(WHERE estado='CONFIRMADO' AND direccion='EGRESO'),0) egresos,
 coalesce(sum(monto) FILTER(WHERE estado='REGISTRADO' AND direccion='EGRESO'),0) egresos_pendientes,
 coalesce(sum("montoAplicado") FILTER(WHERE estado='CONFIRMADO'),0) aplicado,
 coalesce(sum(greatest(monto-"montoAplicado",0)) FILTER(WHERE estado='CONFIRMADO' AND "idPlanPago" IS NOT NULL),0) sin_imputar FROM filtrado
), pagina AS (
 SELECT * FROM filtrado ORDER BY "fechaOperacion" DESC,"claveFila" DESC
 LIMIT (SELECT tamano FROM f) OFFSET (SELECT (pagina-1)*tamano FROM f)
)
SELECT jsonb_build_object('pagina',f.pagina,'tamano',f.tamano,'total',s.total,
 'paginas',greatest(1,ceil(s.total::numeric/f.tamano)::int),
 'items',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY p."fechaOperacion" DESC,p."claveFila" DESC) FROM pagina p),'[]'::jsonb),
 'resumen',jsonb_build_object('confirmado',s.confirmado,'registrado',s.registrado,'anulado',s.anulado,
 'aplicado',s.aplicado,'confirmadoSinImputarFinanciamiento',s.sin_imputar,'egresos',s.egresos,'egresosPendientes',s.egresos_pendientes,'neto',s.confirmado-s.egresos),
 'categorias',coalesce((SELECT jsonb_agg(to_jsonb(q) ORDER BY q.direccion,q.concepto) FROM (SELECT direccion,concepto,sum(monto) monto FROM filtrado WHERE estado='CONFIRMADO' GROUP BY direccion,concepto) q),'[]'::jsonb),
 'conceptosEgreso',coalesce((SELECT jsonb_agg(jsonb_build_object('codigo',c.codigo,'nombre',c.nombre) ORDER BY c.nombre) FROM public.fin_categorias c JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero) WHERE t.codigo='EGRESO'),'[]'::jsonb),
 'cuentasFiltro',sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),'proyectos',coalesce((SELECT jsonb_agg(nombre ORDER BY nombre) FROM (SELECT DISTINCT proyecto AS nombre FROM base WHERE proyecto IS NOT NULL) q),'[]'::jsonb),
 'monedas',coalesce((SELECT jsonb_agg(codigo ORDER BY codigo) FROM public.cfg_monedas WHERE activo),'[]'::jsonb),
 'meses',coalesce((SELECT jsonb_agg(jsonb_build_object('mes',to_char(g.mes,'MM/YYYY'),'confirmado',
 coalesce((SELECT sum(b.monto) FROM filtrado b WHERE b.estado='CONFIRMADO' AND b.direccion='INGRESO'
 AND (b."fechaConfirmacion" AT TIME ZONE 'America/Lima')>=g.mes
 AND (b."fechaConfirmacion" AT TIME ZONE 'America/Lima')<g.mes+interval '1 month'),0),
 'egresos',coalesce((SELECT sum(b.monto) FROM filtrado b WHERE b.estado='CONFIRMADO' AND b.direccion='EGRESO'
 AND (b."fechaConfirmacion" AT TIME ZONE 'America/Lima')>=g.mes
 AND (b."fechaConfirmacion" AT TIME ZONE 'America/Lima')<g.mes+interval '1 month'),0)) ORDER BY g.mes)
 FROM generate_series(date_trunc('month',now() AT TIME ZONE 'America/Lima')-interval '5 months',
 date_trunc('month',now() AT TIME ZONE 'America/Lima'),interval '1 month') g(mes)),'[]'::jsonb)
 ) INTO v_resultado FROM f CROSS JOIN resumen s;
 RETURN v_resultado;
END;
$function$;

REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_historial_financiero_v2(bigint,text,text,text,date,date,text,text,integer,integer,text,bigint,text,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_historial_financiero_v2(bigint,text,text,text,date,date,text,text,integer,integer,text,bigint,text,boolean) TO sgi_backend_user,sigi_app_user;
COMMIT;
