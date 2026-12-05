-- 198: vencimientos y cuentas asociadas a abonos reales; no asigna cuentas a obligaciones impagas.
BEGIN;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_vencidas_separacion_filtros_v4(p_actor bigint, p_estado character varying, p_busqueda character varying, p_pagina integer, p_tamano integer, p_metodo character varying, p_desde date, p_hasta date DEFAULT NULL::date, p_proyecto bigint DEFAULT NULL::bigint,p_cuenta bigint DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE v_estado varchar:=coalesce(nullif(btrim(p_estado),''),'TODOS');v_busqueda text:=coalesce(btrim(p_busqueda),'');v_pagina int:=coalesce(p_pagina,1);v_tamano int:=coalesce(p_tamano,15);v_total bigint;v_items jsonb;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view.'; END IF;
 IF v_estado NOT IN('TODOS','PENDIENTE','VIGENTE','VENCIDA') OR v_pagina NOT BETWEEN 1 AND 100000 OR v_tamano NOT BETWEEN 1 AND 100 OR length(v_busqueda)>120 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros inválidos.'; END IF;
 IF (p_proyecto IS NOT NULL AND p_proyecto<=0) OR p_metodo IS NULL OR (p_metodo<>'TODOS' AND NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE codigo=p_metodo)) OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta) THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de método o fechas inválidos.'; END IF;
 WITH base AS (
       SELECT r.id_reserva AS "idReserva",r.codigo::text AS "codigo",
        r.fecha_vencimiento AS "fechaVencimiento",
        e.codigo::text AS "estadoReserva",el.codigo::text AS "estadoLote",el.nombre::text AS "estadoLoteNombre",
 nullif(btrim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)),'') AS cliente,
        l.codigo::text AS "codigoLote",pr.nombre::text AS "proyecto",
        r.monto_reserva AS "montoReserva",
        CASE WHEN EXISTS(SELECT 1 FROM public.ven_separaciones_grupo_lotes_v1 g WHERE g.id_reserva=r.id_reserva) THEN
          coalesce((SELECT sum(d.monto) FROM public.pag_separaciones_grupo_distribucion_v1 d JOIN public.pag_pagos p USING(id_pago) JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE d.id_reserva=r.id_reserva AND ep.codigo='CONFIRMADO'),0)
          ELSE coalesce((SELECT SUM(p.monto) FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE p.id_reserva=r.id_reserva AND ep.codigo='CONFIRMADO'),0) END::numeric AS "montoConfirmado",
        COALESCE((
          SELECT COUNT(*) FROM public.pag_pagos p
          JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
          WHERE ep.codigo='REGISTRADO' AND ((p.id_reserva=r.id_reserva AND NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago)) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=r.id_reserva))
        ),0)::int AS "pagosEnRevision",
        (EXISTS(SELECT 1 FROM public.ven_separaciones_grupo_lotes_v1 g WHERE g.id_reserva=r.id_reserva) OR EXISTS (
          SELECT 1 FROM public.pag_pagos p
          JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
          WHERE p.id_reserva=r.id_reserva AND ep.codigo<>'ANULADO'
        ) OR EXISTS (
          SELECT 1 FROM public.ven_ventas v JOIN public.cfg_estados_venta ev
            ON ev.id_estado_venta=v.id_estado_venta
          WHERE v.id_lote=r.id_lote AND ev.codigo<>'ANULADA'
        )) AS "requiereRevision",
        r.fecha_reserva AS "fechaReserva",
 coalesce((SELECT string_agg(m.nombre,', ' ORDER BY m.nombre) FROM (SELECT DISTINCT mp.codigo,mp.nombre FROM public.pag_pagos p JOIN public.cfg_metodos_pago mp USING(id_metodo_pago) JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE ((p.id_reserva=r.id_reserva AND NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago)) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=r.id_reserva)) AND ep.codigo<>'ANULADO') m),'—') AS "metodosPago",
 (SELECT string_agg(DISTINCT c.nombre::text, ', ' ORDER BY c.nombre::text) FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago) JOIN public.fin_cuentas_financieras c ON c.id_cuenta_financiera=sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago) WHERE ((p.id_reserva=r.id_reserva AND NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago)) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=r.id_reserva)) AND ep.codigo<>'ANULADO') AS "cuentaReceptora"
      FROM public.ven_reservas r
      JOIN public.cfg_estados_reserva e ON e.id_estado_reserva=r.id_estado_reserva
      JOIN public.inm_lotes l ON l.id_lote=r.id_lote
      JOIN public.cfg_estados_lote el ON el.id_estado_lote=l.id_estado_lote
      JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
 LEFT JOIN public.core_personas per ON per.id_persona=r.id_persona
      WHERE e.codigo IN('PENDIENTE','VIGENTE','VENCIDA') AND r.fecha_vencimiento <= now()
 AND (v_estado='TODOS' OR e.codigo=v_estado)
 AND (p_proyecto IS NULL OR pr.id_proyecto=p_proyecto) AND (p_cuenta IS NULL OR EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago) JOIN public.cfg_metodos_pago mp USING(id_metodo_pago) WHERE ((p.id_reserva=r.id_reserva AND NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago)) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=r.id_reserva)) AND ep.codigo<>'ANULADO' AND sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)=p_cuenta AND (p_metodo='TODOS' OR mp.codigo=p_metodo)))
 AND (p_metodo='TODOS' OR EXISTS(SELECT 1 FROM (SELECT DISTINCT mp.codigo,mp.nombre FROM public.pag_pagos p JOIN public.cfg_metodos_pago mp USING(id_metodo_pago) JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE ((p.id_reserva=r.id_reserva AND NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago)) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=r.id_reserva)) AND ep.codigo<>'ANULADO') m WHERE m.codigo=p_metodo))
 AND (p_desde IS NULL OR (r.fecha_vencimiento AT TIME ZONE 'America/Lima')::date>=p_desde)
 AND (p_hasta IS NULL OR (r.fecha_vencimiento AT TIME ZONE 'America/Lima')::date<=p_hasta)
 AND (v_busqueda='' OR r.codigo ILIKE '%'||v_busqueda||'%' OR l.codigo ILIKE '%'||v_busqueda||'%' OR pr.nombre ILIKE '%'||v_busqueda||'%' OR concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno) ILIKE '%'||v_busqueda||'%')

 ), pagina AS (SELECT * FROM base ORDER BY "fechaVencimiento","idReserva" LIMIT v_tamano OFFSET (v_pagina-1)*v_tamano)
 SELECT (SELECT count(*) FROM base),coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x."fechaVencimiento",x."idReserva") FROM pagina x),'[]'::jsonb) INTO v_total,v_items;
 RETURN jsonb_build_object('cuentasFiltro',sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),'proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre,pr.id_proyecto),'[]'::jsonb) FROM public.inm_proyectos pr),'items',v_items,'total',v_total,'pagina',v_pagina,'tamano',v_tamano,'paginas',greatest(1,ceil(v_total::numeric/v_tamano)::integer),'soloConsulta',true);
END $function$;
CREATE OR REPLACE FUNCTION public.sp_finanzas_conciliar_pago_confirmado_v1(p_actor bigint, p_pago bigint, p_cuenta_financiera bigint, p_categoria bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_pago record;v_cuenta record;v_categoria record;v_movimiento record;
  v_estado_id integer;v_id_movimiento bigint;
  v_vouchers_aprobados integer;v_vouchers_no_aprobados integer;
BEGIN
  IF p_actor IS NULL OR p_actor<=0 OR p_pago IS NULL OR p_pago<=0
     OR p_cuenta_financiera IS NULL OR p_cuenta_financiera<=0
     OR p_categoria IS NULL OR p_categoria<=0 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Actor, pago, cuenta y categoria son obligatorios.';
  END IF;

  IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false) THEN
    RAISE EXCEPTION 'DENEGADO|Se requiere finance.edit.';
  END IF;

  -- El bloqueo del pago serializa conciliaciones concurrentes del mismo recibo.
  SELECT pg.id_pago,pg.codigo,pg.monto,pg.id_moneda,pg.id_reserva,pg.id_venta,
         pg.fecha_operacion,pg.fecha_confirmacion,pg.numero_operacion,
         ep.codigo AS estado,mp.codigo AS metodo
    INTO v_pago
    FROM public.pag_pagos pg
    JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=pg.id_estado_pago
    JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=pg.id_metodo_pago
   WHERE pg.id_pago=p_pago FOR UPDATE OF pg;
 IF EXISTS(SELECT 1 FROM public.pag_pagos pg WHERE pg.id_pago=p_pago AND pg.id_cuenta_declarada IS NOT NULL AND pg.id_cuenta_declarada<>p_cuenta_financiera) THEN RAISE EXCEPTION 'CUENTA_NO_APTA|La cuenta verificada debe coincidir con la declarada.'; END IF;

  IF NOT FOUND OR v_pago.estado<>'CONFIRMADO'
     OR v_pago.fecha_confirmacion IS NULL OR v_pago.id_reserva IS NULL
     OR v_pago.monto<=0 THEN
    RAISE EXCEPTION 'PAGO_NO_APTO|Se requiere un pago de separación confirmado.';
  END IF;

  IF NOT (
    EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p_pago
      AND v_pago.monto=(SELECT sum(d.monto) FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p_pago))
    OR (NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p_pago)
      AND EXISTS(SELECT 1 FROM public.ven_reservas r WHERE r.id_reserva=v_pago.id_reserva AND r.monto_reserva=v_pago.monto))
  ) OR (v_pago.id_venta IS NOT NULL AND NOT EXISTS (
     SELECT 1 FROM public.ven_ventas v
     WHERE v.id_venta=v_pago.id_venta AND v.id_reserva=v_pago.id_reserva
  )) THEN
    RAISE EXCEPTION 'PAGO_INCONSISTENTE|Pago no coincide con reserva o venta.';
  END IF;

  SELECT count(*) FILTER (WHERE ev.codigo='APROBADO'),
         count(*) FILTER (WHERE ev.codigo<>'APROBADO')
    INTO v_vouchers_aprobados,v_vouchers_no_aprobados
    FROM public.pag_vouchers pv
    JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=pv.id_estado_voucher
   WHERE pv.id_pago=p_pago AND pv.activo=true;

  IF v_vouchers_aprobados<>1 OR v_vouchers_no_aprobados<>0 THEN
    RAISE EXCEPTION 'VOUCHER_NO_APTO|Se requiere un unico comprobante activo aprobado.';
  END IF;

  SELECT cu.id_moneda,cu.activo,cu.permite_ingresos,tc.codigo AS tipo
    INTO v_cuenta FROM public.fin_cuentas_financieras cu
    JOIN public.cfg_tipos_cuenta_financiera tc
      ON tc.id_tipo_cuenta_financiera=cu.id_tipo_cuenta_financiera
   WHERE cu.id_cuenta_financiera=p_cuenta_financiera FOR UPDATE OF cu;

  IF NOT FOUND OR v_cuenta.activo IS DISTINCT FROM true
     OR v_cuenta.permite_ingresos IS DISTINCT FROM true
     OR v_cuenta.id_moneda IS DISTINCT FROM v_pago.id_moneda THEN
    RAISE EXCEPTION 'CUENTA_NO_APTA|Cuenta receptora inactiva, no configurada o moneda incorrecta.';
  END IF;

  IF (v_pago.metodo IN ('TRANSFERENCIA','DEPOSITO') AND v_cuenta.tipo<>'BANCO')
     OR (v_pago.metodo='EFECTIVO' AND v_cuenta.tipo<>'CAJA')
     OR (v_pago.metodo='YAPE_PLIN' AND v_cuenta.tipo<>'BILLETERA_DIGITAL') THEN
    RAISE EXCEPTION 'CUENTA_NO_APTA|Tipo de cuenta incompatible con metodo de pago.';
  END IF;

  SELECT cat.activo,tipo.codigo AS tipo INTO v_categoria
    FROM public.fin_categorias cat
    JOIN public.cfg_tipos_movimiento_financiero tipo
      ON tipo.id_tipo_movimiento_financiero=cat.id_tipo_movimiento_financiero
   WHERE cat.id_categoria=p_categoria FOR UPDATE OF cat;

  IF NOT FOUND OR v_categoria.activo IS DISTINCT FROM true
     OR v_categoria.tipo<>'INGRESO' THEN
    RAISE EXCEPTION 'CATEGORIA_NO_APTA|Se requiere categoria activa de INGRESO.';
  END IF;

  SELECT e.id_estado_movimiento_financiero INTO v_estado_id
    FROM public.cfg_estados_movimiento_financiero e
   WHERE e.codigo='CONFIRMADO' AND e.activo=true;

  IF v_estado_id IS NULL THEN
    RAISE EXCEPTION 'CONFIGURACION_INVALIDA|Estado financiero confirmado no configurado.';
  END IF;

  SELECT fm.id_movimiento,fm.id_cuenta_financiera,fm.id_categoria,
         fm.monto,e.codigo AS estado
    INTO v_movimiento
    FROM public.fin_movimientos fm
    JOIN public.cfg_estados_movimiento_financiero e
      ON e.id_estado_movimiento_financiero=fm.id_estado_movimiento_financiero
   WHERE fm.id_pago=p_pago FOR UPDATE OF fm;

  IF FOUND THEN
    IF v_movimiento.id_cuenta_financiera<>p_cuenta_financiera
       OR v_movimiento.id_categoria<>p_categoria
       OR v_movimiento.monto<>v_pago.monto
       OR v_movimiento.estado<>'CONFIRMADO' THEN
      RAISE EXCEPTION 'CONCILIACION_CONFLICTO|Movimiento previo distinto. Requiere revision.';
    END IF;

    RETURN jsonb_build_object(
      'success',true,'estado','YA_CONCILIADO','idMovimiento',v_movimiento.id_movimiento,
      'idPago',p_pago,'codigoPago',v_pago.codigo,'idCuentaFinanciera',p_cuenta_financiera,
      'idCategoria',p_categoria,'monto',v_pago.monto
    );
  END IF;

  INSERT INTO public.fin_movimientos(
    id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,
    id_pago,codigo,monto,fecha_movimiento,numero_operacion,
    concepto,descripcion,id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion
  ) VALUES (
    p_categoria,p_cuenta_financiera,v_estado_id,p_pago,
    'FIN-PAG-'||p_pago::text,v_pago.monto,v_pago.fecha_operacion,v_pago.numero_operacion,
    left('Ingreso por separacion - '||v_pago.codigo,180),
    left('Cobranza confirmada por Finanzas; pago '||v_pago.codigo||
      ', reserva '||v_pago.id_reserva::text,500),
    p_actor,p_actor,now()
  ) RETURNING id_movimiento INTO v_id_movimiento;

  RETURN jsonb_build_object(
    'success',true,'estado','CONCILIADO','idMovimiento',v_id_movimiento,
    'idPago',p_pago,'codigoPago',v_pago.codigo,'idCuentaFinanciera',p_cuenta_financiera,
    'idCategoria',p_categoria,'monto',v_pago.monto
  );
END;
$function$;
CREATE FUNCTION sgi_finanzas_privado.sp_fin_cuotas_vencidas_v2(p_actor bigint,p_pagina integer,p_tamano integer,p_busqueda varchar DEFAULT NULL,p_proyecto bigint DEFAULT NULL,p_metodo varchar DEFAULT 'TODOS',p_desde date DEFAULT NULL,p_hasta date DEFAULT NULL,p_cuenta bigint DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE resultado jsonb; corte date:=(now() AT TIME ZONE 'America/Lima')::date; texto text:=btrim(coalesce(p_busqueda,''));
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view.'; END IF;
 IF p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 10000 OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100 OR length(texto)>120 OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta) OR (p_proyecto IS NOT NULL AND p_proyecto<=0) OR (p_cuenta IS NOT NULL AND p_cuenta<=0) OR p_metodo IS NULL OR (p_metodo<>'TODOS' AND NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE codigo=p_metodo)) THEN RAISE EXCEPTION 'FILTROS_INVALIDOS|Filtros de cuotas vencidas inválidos.'; END IF;
 WITH obligaciones AS (
 SELECT a.*,l.codigo lote,pr.nombre proyecto,pr.id_proyecto
 FROM public.fn_fin_alertas_cuotas_base_v1(corte) a JOIN public.ven_ventas v USING(id_venta) JOIN public.inm_lotes l ON l.id_lote=v.id_lote JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
 WHERE a.tipo_alerta='CUOTA_VENCIDA'
 AND (p_proyecto IS NULL OR pr.id_proyecto=p_proyecto)
 AND (p_desde IS NULL OR a.fecha_vencimiento>=p_desde)
 AND (p_hasta IS NULL OR a.fecha_vencimiento<=p_hasta)
 AND (texto='' OR concat_ws(' ',a.codigo_venta,a.comprador,l.codigo,pr.nombre) ILIKE '%'||texto||'%')
 ), cobros AS (
 SELECT c.id_cuota,c.id_pago FROM public.pag_cargas_voucher_cuota c WHERE c.id_pago IS NOT NULL
 UNION SELECT d.id_cuota,c.id_pago FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 d JOIN public.pag_cargas_voucher_cuota c USING(id_carga) WHERE c.id_pago IS NOT NULL
 UNION SELECT a.id_cuota,a.id_pago FROM public.pag_aplicaciones_pago a WHERE a.id_cuota IS NOT NULL AND a.activo
 ), asociados AS (
 SELECT c.id_cuota,p.id_pago,m.codigo metodo,m.nombre nombre_metodo,sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago) cuenta
 FROM cobros c JOIN public.pag_pagos p USING(id_pago) JOIN public.cfg_estados_pago e USING(id_estado_pago) JOIN public.cfg_metodos_pago m USING(id_metodo_pago)
 WHERE e.codigo IN ('REGISTRADO','CONFIRMADO')
 ), base AS (
 SELECT o.*,
 (SELECT string_agg(DISTINCT a.nombre_metodo::text,', ' ORDER BY a.nombre_metodo::text) FROM asociados a WHERE a.id_cuota=o.id_cuota) metodos,
 (SELECT string_agg(DISTINCT cf.nombre::text,', ' ORDER BY cf.nombre::text) FROM asociados a JOIN public.fin_cuentas_financieras cf ON cf.id_cuenta_financiera=a.cuenta WHERE a.id_cuota=o.id_cuota) cuentas
 FROM obligaciones o WHERE (p_metodo='TODOS' AND p_cuenta IS NULL) OR EXISTS(SELECT 1 FROM asociados a WHERE a.id_cuota=o.id_cuota AND (p_metodo='TODOS' OR a.metodo=p_metodo) AND (p_cuenta IS NULL OR a.cuenta=p_cuenta))
 ), pagina AS (SELECT * FROM base ORDER BY fecha_vencimiento,id_cuota LIMIT p_tamano OFFSET (p_pagina-1)*p_tamano)
 SELECT jsonb_build_object('fechaCorte',corte,'tipo','CUOTA_VENCIDA','pagina',p_pagina,'tamano',p_tamano,'total',(SELECT count(*) FROM base),'paginas',greatest(1,ceil((SELECT count(*) FROM base)::numeric/p_tamano)::int),'proximas',0,'vencidas',(SELECT count(*) FROM base),'montoProximo',0,'montoVencido',(SELECT coalesce(sum(saldo_cuota),0) FROM base),
 'proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id_proyecto,'nombre',nombre) ORDER BY nombre),'[]'::jsonb) FROM public.inm_proyectos),
 'cuentasFiltro',sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),
 'items',(SELECT coalesce(jsonb_agg(jsonb_build_object('idCuota',a.id_cuota,'idPlanPago',a.id_plan_pago,'idVenta',a.id_venta,'codigoVenta',a.codigo_venta,'idCliente',a.id_cliente,'comprador',a.comprador,'lote',a.lote,'proyecto',a.proyecto,'numeroCuota',a.numero_cuota,'fechaVencimiento',to_char(a.fecha_vencimiento,'YYYY-MM-DD'),'montoCuota',a.monto_cuota,'abonadoConfirmado',a.abonado_confirmado,'saldoCuota',a.saldo_cuota,'estadoCuota',a.estado_cuota,'tipoAlerta',a.tipo_alerta,'diasMora',a.dias_mora,'diasParaVencer',a.dias_para_vencer,'metodosPago',a.metodos,'cuentaReceptora',a.cuentas) ORDER BY a.fecha_vencimiento,a.id_cuota),'[]'::jsonb) FROM pagina a)) INTO resultado;
 RETURN resultado;
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_vencidas_separacion_filtros_v4(bigint,varchar,varchar,integer,integer,varchar,date,date,bigint,bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_vencidas_separacion_filtros_v4(bigint,varchar,varchar,integer,integer,varchar,date,date,bigint,bigint) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_cuotas_vencidas_v2(bigint,integer,integer,varchar,bigint,varchar,date,date,bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_cuotas_vencidas_v2(bigint,integer,integer,varchar,bigint,varchar,date,date,bigint) TO sigi_app_user,sgi_backend_user;
COMMIT;
