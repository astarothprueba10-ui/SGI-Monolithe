-- 220: correo de rechazo de financiación, cola privada transaccional.
-- Solo eventos nuevos; no se reenvían rechazos históricos. No cambia pagos ni saldos.
BEGIN;
CREATE TABLE IF NOT EXISTS sgi_finanzas_privado.avisos_correo_rechazo_v1 (
 id_voucher bigint PRIMARY KEY REFERENCES public.pag_vouchers(id_voucher),
 id_venta bigint NOT NULL REFERENCES public.ven_ventas(id_venta),
 id_persona bigint NOT NULL REFERENCES public.core_personas(id_persona),
 codigo_venta text NOT NULL, proyecto text NOT NULL, lote text NOT NULL,
 concepto text NOT NULL, monto numeric NOT NULL CHECK(monto>0),
 moneda text NOT NULL, fecha_operacion date NOT NULL, motivo text NOT NULL,
 ruta text NOT NULL CHECK(ruta='/portal/pagos' OR ruta ~ '^/portal/pagos[?]reintento=[0-9]+$'),
 creado_en timestamptz NOT NULL DEFAULT now(),
 estado text NOT NULL DEFAULT 'PENDIENTE' CHECK(estado IN ('PENDIENTE','ENVIADO','OMITIDO','AGOTADO')),
 intentos integer NOT NULL DEFAULT 0 CHECK(intentos BETWEEN 0 AND 6),
 intentar_en timestamptz NOT NULL DEFAULT now(),
 finalizado_en timestamptz,
 ultimo_error text
);
ALTER TABLE sgi_finanzas_privado.avisos_correo_rechazo_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_finanzas_privado.avisos_correo_rechazo_v1 FROM PUBLIC,anon,authenticated,sgi_backend_user,sigi_app_user;
CREATE INDEX IF NOT EXISTS idx_avisos_correo_rechazo_pendientes ON sgi_finanzas_privado.avisos_correo_rechazo_v1(intentar_en,id_voucher) WHERE estado='PENDIENTE';
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.trg_encolar_correo_rechazo_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $fn$
BEGIN
 IF NOT NEW.activo OR NOT EXISTS(SELECT 1 FROM public.cfg_estados_voucher e WHERE e.id_estado_voucher=NEW.id_estado_voucher AND e.codigo='RECHAZADO') THEN RETURN NEW; END IF;
 INSERT INTO sgi_finanzas_privado.avisos_correo_rechazo_v1(id_voucher,id_venta,id_persona,codigo_venta,proyecto,lote,concepto,monto,moneda,fecha_operacion,motivo,ruta)
 SELECT NEW.id_voucher,v.id_venta,d.id_persona,v.codigo,pr.nombre,l.codigo,
  CASE WHEN q.numero_cuota IS NOT NULL THEN 'Cuota N.º '||q.numero_cuota
   WHEN ci.id_voucher IS NOT NULL THEN 'Inicial de financiamiento' ELSE 'Pago de financiamiento' END,
  p.monto,mon.codigo,(p.fecha_operacion AT TIME ZONE 'America/Lima')::date,
  coalesce(nullif(btrim(NEW.motivo_rechazo),''),'Consulta el detalle de tu comprobante en el portal.'),
  CASE WHEN cc.id_voucher IS NOT NULL OR ci.id_voucher IS NOT NULL THEN '/portal/pagos?reintento='||NEW.id_voucher ELSE '/portal/pagos' END
 FROM public.pag_pagos p
 JOIN public.pag_planes_pago pp ON pp.id_plan_pago=p.id_plan_pago
 JOIN public.ven_ventas v ON v.id_venta=pp.id_venta
 JOIN public.inm_lotes l ON l.id_lote=v.id_lote
 JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
 JOIN public.cfg_monedas mon ON mon.id_moneda=p.id_moneda
 LEFT JOIN LATERAL (SELECT c.id_voucher,c.id_cuota FROM public.pag_cargas_voucher_cuota c WHERE c.id_voucher=NEW.id_voucher AND c.id_pago=p.id_pago AND c.id_venta=v.id_venta ORDER BY c.id_carga LIMIT 1) cc ON true
 LEFT JOIN public.pag_cuotas q ON q.id_cuota=cc.id_cuota AND q.id_plan_pago=pp.id_plan_pago
 LEFT JOIN LATERAL (SELECT c.id_voucher FROM public.pag_cargas_voucher_inicial_v1 c WHERE c.id_voucher=NEW.id_voucher AND c.id_pago=p.id_pago AND c.id_venta=v.id_venta LIMIT 1) ci ON true
 JOIN LATERAL (
  SELECT cl.id_persona FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente)
  JOIN public.core_personas pe ON pe.id_persona=cl.id_persona AND pe.activo
  WHERE vc.id_venta=v.id_venta AND cl.activo
   AND (vc.titular OR EXISTS(SELECT 1 FROM public.seg_usuarios u WHERE u.id_usuario=NEW.id_usuario_carga AND u.id_persona=cl.id_persona))
  ORDER BY EXISTS(SELECT 1 FROM public.seg_usuarios u WHERE u.id_usuario=NEW.id_usuario_carga AND u.id_persona=cl.id_persona) DESC,vc.titular DESC,vc.id_venta_cliente LIMIT 1
 ) d ON true
 WHERE p.id_pago=NEW.id_pago AND p.id_reserva IS NULL AND p.monto>0
 ON CONFLICT(id_voucher) DO NOTHING;
 RETURN NEW;
END;
$fn$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.trg_encolar_correo_rechazo_v1() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS trg_encolar_correo_rechazo_v1 ON public.pag_vouchers;
CREATE TRIGGER trg_encolar_correo_rechazo_v1 AFTER UPDATE OF id_estado_voucher ON public.pag_vouchers FOR EACH ROW
 WHEN (OLD.id_estado_voucher IS DISTINCT FROM NEW.id_estado_voucher)
 EXECUTE FUNCTION sgi_finanzas_privado.trg_encolar_correo_rechazo_v1();

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_reservar_correo_rechazo_v1()
RETURNS TABLE(id_voucher bigint,intento integer,destinatario text,nombre text,codigo_venta text,proyecto text,lote text,concepto text,monto numeric,moneda text,fecha_operacion date,motivo text,ruta text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $fn$
BEGIN
 UPDATE sgi_finanzas_privado.avisos_correo_rechazo_v1 a SET estado='AGOTADO',finalizado_en=now(),ultimo_error='LIMITE_INTENTOS'
 WHERE a.estado='PENDIENTE' AND a.intentos>=6 AND a.intentar_en<=now();
 RETURN QUERY
 WITH candidato AS (
 SELECT a.id_voucher FROM sgi_finanzas_privado.avisos_correo_rechazo_v1 a
 WHERE a.estado='PENDIENTE' AND a.intentos<6 AND a.intentar_en<=now()
 ORDER BY a.intentar_en,a.id_voucher LIMIT 1 FOR UPDATE SKIP LOCKED
 ), reservado AS (
 UPDATE sgi_finanzas_privado.avisos_correo_rechazo_v1 a SET intentos=a.intentos+1,intentar_en=now()+interval '15 minutes'
 FROM candidato c WHERE a.id_voucher=c.id_voucher RETURNING a.*
 )
 SELECT a.id_voucher,a.intentos,contacto.valor::text,concat_ws(' ',pe.nombres,pe.apellido_paterno)::text,
 a.codigo_venta,a.proyecto,a.lote,a.concepto,a.monto,a.moneda,a.fecha_operacion,a.motivo,a.ruta
 FROM reservado a LEFT JOIN public.core_personas pe ON pe.id_persona=a.id_persona AND pe.activo
 LEFT JOIN LATERAL (
 SELECT c.valor FROM public.core_personas_contactos c JOIN public.cfg_tipos_contacto t USING(id_tipo_contacto)
 WHERE pe.id_persona IS NOT NULL AND c.id_persona=a.id_persona AND t.codigo='EMAIL' AND t.activo AND c.principal AND c.verificado AND c.activo AND c.permite_notificaciones
 AND EXISTS(SELECT 1 FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente) WHERE vc.id_venta=a.id_venta AND cl.id_persona=a.id_persona AND cl.activo)
 AND EXISTS(SELECT 1 FROM public.pag_vouchers v JOIN public.cfg_estados_voucher ev USING(id_estado_voucher) JOIN public.pag_pagos p USING(id_pago) JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE v.id_voucher=a.id_voucher AND v.activo AND ev.codigo='RECHAZADO' AND ep.codigo='ANULADO' AND p.fecha_confirmacion IS NULL)
 ORDER BY c.id_persona_contacto DESC LIMIT 1
 ) contacto ON true;
END;
$fn$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_finalizar_correo_rechazo_v1(p_voucher bigint,p_intento integer,p_resultado text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $fn$
BEGIN
 IF p_resultado NOT IN ('ENVIADO','OMITIDO','FALLO') OR p_resultado IS NULL THEN RAISE EXCEPTION 'RESULTADO_INVALIDO'; END IF;
 UPDATE sgi_finanzas_privado.avisos_correo_rechazo_v1 a SET
 estado=CASE WHEN p_resultado='FALLO' AND a.intentos<6 THEN 'PENDIENTE' WHEN p_resultado='FALLO' THEN 'AGOTADO' ELSE p_resultado END,
 intentar_en=CASE WHEN p_resultado='FALLO' THEN now()+make_interval(mins=>5*a.intentos) ELSE a.intentar_en END,
 finalizado_en=CASE WHEN p_resultado='FALLO' AND a.intentos<6 THEN NULL ELSE now() END,
 ultimo_error=CASE WHEN p_resultado='FALLO' THEN 'ENVIO_FALLIDO' WHEN p_resultado='OMITIDO' THEN 'SIN_CORREO_AUTORIZADO_O_VOUCHER_NO_VIGENTE' ELSE NULL END
 WHERE a.id_voucher=p_voucher AND a.intentos=p_intento AND a.estado='PENDIENTE';
 RETURN FOUND;
END;
$fn$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_reservar_correo_rechazo_v1(),sgi_finanzas_privado.sp_finalizar_correo_rechazo_v1(bigint,integer,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_reservar_correo_rechazo_v1(),sgi_finanzas_privado.sp_finalizar_correo_rechazo_v1(bigint,integer,text) TO sgi_backend_user,sigi_app_user;
CREATE OR REPLACE FUNCTION public.sp_portal_cliente_alertas_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_crono jsonb;
 v_vouchers jsonb;
 v_docs jsonb;
 v_items jsonb;
BEGIN
 -- No leer notificaciones RRHH ni las generadas en fechas anteriores:
 -- las alertas dependen siempre de saldos y estados actuales del propio plan.
 v_crono:=public.sp_portal_cliente_cronograma_v1(p_actor);
 v_vouchers:=public.sp_portal_cliente_vouchers_v1(p_actor);
 v_docs:=public.sp_portal_cliente_documentos_v1(p_actor);
 WITH fuentes AS (
  SELECT
   'CUOTA_'||(q.value->>'estadoCalculado')||':'||(q.value->>'idCuota') AS id,
   CASE WHEN ((q.value->>'cuotaAtrasada'))::boolean THEN 'CUOTA_VENCIDA'
        ELSE 'CUOTA_PROXIMA' END tipo,
   CASE WHEN ((q.value->>'cuotaAtrasada'))::boolean THEN 'critico'
        ELSE 'atencion' END nivel,
   CASE WHEN ((q.value->>'cuotaAtrasada'))::boolean THEN 'Cuota vencida'
        ELSE 'Próximo vencimiento' END titulo,
   'Compra '||(op.value->>'codigoVenta')||', cuota '||(q.value->>'numero')||
     ': saldo S/ '||to_char(((q.value->>'saldoCuota'))::numeric,'FM999999999.00')||
     ', vence el '||(q.value->>'fechaVencimiento')||'.' AS detalle,
   '/portal/cronograma'::text ruta,'Ver cronograma'::text accion,
   CASE WHEN ((q.value->>'cuotaAtrasada'))::boolean THEN 1 ELSE 3 END prioridad,
   (q.value->>'fechaVencimiento') AS fecha_evento
  FROM jsonb_array_elements(v_crono->'items') op(value)
  CROSS JOIN LATERAL jsonb_array_elements(op.value->'cuotas') q(value)
  WHERE ((q.value->>'saldoCuota'))::numeric>0
    AND (((q.value->>'cuotaAtrasada'))::boolean
         OR ((q.value->>'proxima7Dias'))::boolean)
  UNION ALL
  SELECT 'VOUCHER:'||(v.value->>'idVoucher'),
   CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO' THEN 'VOUCHER_RECHAZADO'
        ELSE 'VOUCHER_PENDIENTE' END,
   CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO' THEN 'critico' ELSE 'info' END,
   CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO' THEN 'Voucher rechazado'
        ELSE 'Voucher en revisión' END,
   'Compra '||(v.value->>'codigoVenta')||CASE WHEN v.value->>'destino'='CUOTA' THEN ', cuota '||coalesce(v.value->>'numeroCuota','') WHEN v.value->>'destino'='INICIAL' THEN ', inicial' ELSE '' END||': '||
     CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO'
       THEN 'Finanzas rechazó el comprobante. '||
          coalesce(nullif((v.value->>'motivoRechazo'),''),'Revise el expediente.')
       ELSE 'El comprobante fue recibido y no reduce el saldo hasta su aplicación.' END,
   CASE WHEN v.value->>'estadoVoucher'='RECHAZADO' THEN '/portal/pagos?reintento='||(v.value->>'idVoucher') ELSE '/portal/pagos' END,
   CASE WHEN v.value->>'estadoVoucher'='RECHAZADO' THEN 'Registrar nuevo comprobante' ELSE 'Ver comprobantes' END,
   CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO' THEN 2 ELSE 4 END,
   coalesce(v.value->>'fechaRevision',v.value->>'fechaRegistro')
  FROM jsonb_array_elements(v_vouchers->'comprobantes') v(value)
  WHERE (v.value->>'estadoVoucher') IN ('PENDIENTE','RECHAZADO')
  AND ((v.value->>'estadoVoucher')='PENDIENTE' OR EXISTS (
   SELECT 1 FROM jsonb_array_elements(v_vouchers->'operaciones') op(value)
   WHERE op.value->>'idVenta'=v.value->>'idVenta' AND (op.value->>'planActivo')::boolean
     AND ((v.value->>'destino'='INICIAL' AND (op.value->>'saldoInicial')::numeric>0)
     OR (v.value->>'destino'='CUOTA' AND EXISTS(SELECT 1 FROM jsonb_array_elements(op.value->'cuotas') c(value)
           WHERE c.value->>'numero'=v.value->>'numeroCuota' AND (c.value->>'saldo')::numeric>0)))
  ))
  UNION ALL
  SELECT 'DOCUMENTO:'||(d.value->>'tipo')||':'||(d.value->>'idDocumento'),
    'DOCUMENTO_PUBLICADO','info','Documento disponible',
    'Compra '||(d.value->>'codigoVenta')||': '||(d.value->>'nombre')||
      ' publicado para consulta privada.',
    '/portal/documentos','Ver documentos',5,(d.value->>'fechaPublicacion')
  FROM jsonb_array_elements(v_docs->'items') d(value)
  WHERE ((d.value->>'fechaPublicacion'))::date
    BETWEEN (now() AT TIME ZONE 'America/Lima')::date-7
        AND (now() AT TIME ZONE 'America/Lima')::date
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'id',f.id,'tipo',f.tipo,'nivel',f.nivel,
   'titulo',f.titulo,'detalle',f.detalle,'ruta',f.ruta,'accion',f.accion
 ) ORDER BY f.prioridad,f.fecha_evento,f.id),'[]'::jsonb)
 INTO v_items FROM (SELECT * FROM fuentes ORDER BY prioridad,fecha_evento,id LIMIT 100) f;
 RETURN jsonb_build_object('items',v_items,'total',jsonb_array_length(v_items),
   'fechaCorte',v_crono->>'fechaCorte',
   'fuente','CRONOGRAMA_VOUCHERS_DOCUMENTOS_REALES');
END;
$function$;
COMMIT;
