-- 271: exponer fecha registrada y mantener la cuenta original al conciliar.
BEGIN;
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
 IF NOT EXISTS(SELECT 1 FROM public.pag_pagos pg WHERE pg.id_pago=p_pago AND pg.id_cuenta_declarada=p_cuenta_financiera) AND NOT EXISTS(SELECT 1 FROM public.fin_movimientos fm WHERE fm.id_pago=p_pago AND fm.id_cuenta_financiera=p_cuenta_financiera) THEN RAISE EXCEPTION 'CUENTA_NO_APTA|La cuenta verificada debe coincidir con la declarada.'; END IF;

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

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_vouchers_separacion_filtros_v3(p_actor bigint, p_estado character varying, p_busqueda character varying, p_pagina integer, p_tamano integer, p_metodo character varying, p_desde date, p_hasta date DEFAULT NULL::date, p_proyecto bigint DEFAULT NULL::bigint, p_cuenta bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
    v_total bigint;
    v_items jsonb;
    v_pagina integer := coalesce(p_pagina,1);
    v_tamano integer := coalesce(p_tamano,20);
    v_estado varchar := coalesce(nullif(btrim(p_estado),''),'TODOS');
    v_busqueda text := coalesce(nullif(btrim(p_busqueda),''),'');
BEGIN
    IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor, 'finance.view'::varchar),false) THEN
        RAISE EXCEPTION 'DENEGADO|No tiene autorizacion para consultar Finanzas.';
    END IF;
    IF v_pagina<1 OR v_pagina>100000 OR v_tamano<1 OR v_tamano>100 OR length(v_busqueda)>120
       OR v_estado NOT IN ('TODOS','PENDIENTE','APROBADO','RECHAZADO') THEN
        RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de comprobantes invalidos.';
    END IF;

IF (p_proyecto IS NOT NULL AND p_proyecto<=0) OR p_metodo IS NULL OR (p_metodo<>'TODOS' AND NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE codigo=p_metodo)) OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta) THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de método o fechas inválidos.'; END IF;
    SELECT count(*) INTO v_total
      FROM public.pag_vouchers v
      JOIN public.pag_pagos p ON p.id_pago=v.id_pago AND p.id_reserva IS NOT NULL
      JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
      JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
      JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
      JOIN public.core_personas per ON per.id_persona=r.id_persona
      JOIN public.inm_lotes l ON l.id_lote=r.id_lote
      JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
     WHERE (v_estado='TODOS' OR (ev.codigo=v_estado AND v.activo))
 AND (p_proyecto IS NULL OR pr.id_proyecto=p_proyecto)
 AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_cuenta IS NULL OR sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)=p_cuenta)
 AND (p_desde IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date>=p_desde)
 AND (p_hasta IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date<=p_hasta)

       AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
            OR p.codigo ILIKE '%'||v_busqueda||'%'
            OR r.codigo ILIKE '%'||v_busqueda||'%'
            OR l.codigo ILIKE '%'||v_busqueda||'%'
 OR pr.nombre ILIKE '%'||v_busqueda||'%'
            OR concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno) ILIKE '%'||v_busqueda||'%');

    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id_voucher DESC),'[]'::jsonb)
      INTO v_items
    FROM (
        SELECT (SELECT a.id_grupo::text FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AS id_grupo,
    (SELECT string_agg(l2.codigo, ', ' ORDER BY l2.codigo) FROM public.pag_separaciones_grupo_abonos_v1 a JOIN public.ven_separaciones_grupo_lotes_v1 g USING(id_grupo) JOIN public.ven_reservas r2 USING(id_reserva) JOIN public.inm_lotes l2 ON l2.id_lote=r2.id_lote WHERE a.id_pago=p.id_pago) AS lotes_grupo, v.id_voucher,v.codigo codigo_voucher,ev.codigo estado_voucher,
               ev.nombre nombre_estado_voucher,v.nombre_archivo_original nombre_archivo,
               v.clave_archivo,v.tipo_mime,v.tamanio_bytes,v.fecha_carga,
               p.id_pago,p.codigo codigo_pago,ep.codigo estado_pago,p.monto,p.fecha_operacion,
               mp.codigo metodo_pago,mp.nombre nombre_metodo_pago,p.numero_operacion,p.id_cuenta_declarada,sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)) AS cuenta_receptora,
               r.id_reserva,r.codigo codigo_reserva,r.fecha_reserva,r.fecha_vencimiento,
               r.id_lote,l.codigo codigo_lote,pr.nombre AS proyecto,r.id_persona,
               btrim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) nombre_cliente,
               (SELECT d.numero_documento FROM public.core_personas_documentos d
                WHERE d.id_persona=r.id_persona AND d.activo=true
                ORDER BY d.principal DESC,d.id_persona_documento DESC LIMIT 1) documento_cliente,
               v.fecha_validacion,v.motivo_rechazo,v.observaciones_validacion,v.activo,
 (ev.codigo='PENDIENTE' AND v.activo AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.separacion_observaciones_v1 o WHERE o.id_voucher=v.id_voucher AND o.subsanado_en IS NULL)) AS observado,
 (SELECT o.motivo FROM sgi_finanzas_privado.separacion_observaciones_v1 o WHERE o.id_voucher=v.id_voucher) AS motivo_observacion
          FROM public.pag_vouchers v
          JOIN public.pag_pagos p ON p.id_pago=v.id_pago AND p.id_reserva IS NOT NULL
          JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
          JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
          JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
          JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
          JOIN public.core_personas per ON per.id_persona=r.id_persona
          JOIN public.inm_lotes l ON l.id_lote=r.id_lote
      JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
         WHERE (v_estado='TODOS' OR (ev.codigo=v_estado AND v.activo))
 AND (p_proyecto IS NULL OR pr.id_proyecto=p_proyecto)
 AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_cuenta IS NULL OR sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)=p_cuenta)
 AND (p_desde IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date>=p_desde)
 AND (p_hasta IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date<=p_hasta)

           AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
                OR p.codigo ILIKE '%'||v_busqueda||'%'
                OR r.codigo ILIKE '%'||v_busqueda||'%'
                OR l.codigo ILIKE '%'||v_busqueda||'%'
 OR pr.nombre ILIKE '%'||v_busqueda||'%'
                OR concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno) ILIKE '%'||v_busqueda||'%')
         ORDER BY v.id_voucher DESC
         LIMIT v_tamano OFFSET (v_pagina-1)*v_tamano
    ) x;

    RETURN jsonb_build_object('cuentasFiltro',sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),'proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre,pr.id_proyecto),'[]'::jsonb) FROM public.inm_proyectos pr),'items',v_items,'total',v_total,'pagina',v_pagina,
                               'tamano',v_tamano,'paginas',greatest(1,ceil(v_total::numeric/v_tamano)::integer));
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
      p.id_pago,p.fecha_operacion,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ELSE p.codigo END AS codigo_pago,p.id_venta,p.id_plan_pago,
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
      p.id_pago,p.fecha_operacion,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ELSE p.codigo END AS codigo_pago,p.id_venta,p.id_plan_pago,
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
COMMIT;
