-- 254: avisos transaccionales de pagos, sin reenvío histórico.
BEGIN;
CREATE TABLE sgi_finanzas_privado.avisos_correo_pago_v1 (
 id_aviso bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_pago bigint NOT NULL REFERENCES public.pag_pagos(id_pago),
 evento text NOT NULL CHECK(evento IN ('RECIBIDO','CONFIRMADO','RECHAZADO')),
 id_persona bigint NOT NULL REFERENCES public.core_personas(id_persona),
 id_venta bigint REFERENCES public.ven_ventas(id_venta),
 id_reserva bigint REFERENCES public.ven_reservas(id_reserva),
 referencia text NOT NULL,codigo_pago text NOT NULL,proyecto text NOT NULL,lote text NOT NULL,
 concepto text NOT NULL,monto numeric NOT NULL CHECK(monto>0),moneda text NOT NULL,
 fecha_operacion date NOT NULL,fecha_evento timestamptz NOT NULL DEFAULT now(),motivo text,
 estado text NOT NULL DEFAULT 'PENDIENTE' CHECK(estado IN ('PENDIENTE','ENVIADO','OMITIDO','AGOTADO')),
 intentos integer NOT NULL DEFAULT 0 CHECK(intentos BETWEEN 0 AND 6),
 intentar_en timestamptz NOT NULL DEFAULT now(),finalizado_en timestamptz,ultimo_error text,
 UNIQUE(id_pago,evento), CHECK(id_venta IS NOT NULL OR id_reserva IS NOT NULL)
);
ALTER TABLE sgi_finanzas_privado.avisos_correo_pago_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_finanzas_privado.avisos_correo_pago_v1 FROM PUBLIC,anon,authenticated,service_role,sgi_backend_user,sigi_app_user;
CREATE INDEX idx_avisos_correo_pago_pendientes ON sgi_finanzas_privado.avisos_correo_pago_v1(intentar_en,id_aviso) WHERE estado='PENDIENTE';

CREATE FUNCTION sgi_finanzas_privado.fn_encolar_aviso_pago_v1(p_pago bigint)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 INSERT INTO sgi_finanzas_privado.avisos_correo_pago_v1(id_pago,evento,id_persona,id_venta,id_reserva,referencia,codigo_pago,proyecto,lote,concepto,monto,moneda,fecha_operacion,motivo)
 SELECT p.id_pago,CASE ep.codigo WHEN 'REGISTRADO' THEN 'RECIBIDO' WHEN 'CONFIRMADO' THEN 'CONFIRMADO' ELSE 'RECHAZADO' END,
   coalesce(re.id_persona,tit.id_persona),ve.id_venta,re.id_reserva,
   coalesce(re.codigo,ve.codigo),p.codigo,pr.nombre,l.codigo,
   CASE WHEN re.id_reserva IS NOT NULL THEN 'Separación de lote'
     WHEN cuotas.numeros IS NOT NULL THEN CASE WHEN cuotas.cantidad>1 THEN 'Cuotas N.º ' ELSE 'Cuota N.º ' END||cuotas.numeros
     WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_pago=p.id_pago) THEN 'Inicial de financiamiento'
     WHEN pre.modalidad='LIQUIDACION_TOTAL' THEN 'Liquidación anticipada'
     WHEN pre.modalidad='REDUCIR_PLAZO' THEN 'Amortización · reducir plazo'
     WHEN pre.modalidad='REDUCIR_CUOTA' THEN 'Amortización · reducir cuota'
     WHEN mv.codigo='CONTADO' THEN 'Venta al contado'
     WHEN p.id_plan_pago IS NOT NULL THEN 'Pago de financiamiento'
     ELSE 'Pago de venta' END,
   p.monto,mon.codigo,(p.fecha_operacion AT TIME ZONE 'America/Lima')::date,
   CASE WHEN ep.codigo='ANULADO' THEN coalesce(nullif(btrim(vr.motivo_rechazo),''),'Consulta con la inmobiliaria para revisar tu comprobante.') END
 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago)
 JOIN public.cfg_monedas mon USING(id_moneda)
 LEFT JOIN public.pag_planes_pago pp ON pp.id_plan_pago=p.id_plan_pago
 LEFT JOIN public.ven_reservas re ON re.id_reserva=p.id_reserva
 LEFT JOIN public.ven_ventas ve ON ve.id_venta=coalesce(p.id_venta,pp.id_venta)
 LEFT JOIN public.cfg_modalidades_venta mv ON mv.id_modalidad_venta=ve.id_modalidad_venta
 JOIN public.inm_lotes l ON l.id_lote=coalesce(re.id_lote,ve.id_lote)
 JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
 LEFT JOIN LATERAL (
   SELECT cl.id_persona FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente)
   JOIN public.core_personas pe ON pe.id_persona=cl.id_persona AND pe.activo
   WHERE vc.id_venta=ve.id_venta AND cl.activo
   AND (vc.titular OR EXISTS(SELECT 1 FROM public.seg_usuarios u WHERE u.id_usuario=p.id_usuario_registro AND u.id_persona=cl.id_persona))
   ORDER BY EXISTS(SELECT 1 FROM public.seg_usuarios u WHERE u.id_usuario=p.id_usuario_registro AND u.id_persona=cl.id_persona) DESC,vc.titular DESC,vc.id_venta_cliente LIMIT 1
 ) tit ON true
 LEFT JOIN LATERAL (
   SELECT string_agg(q.numero_cuota::text,', ' ORDER BY q.numero_cuota) numeros,count(*) cantidad
   FROM (SELECT DISTINCT coalesce(d.id_cuota,c.id_cuota) id_cuota FROM public.pag_cargas_voucher_cuota c
   LEFT JOIN sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 d USING(id_carga) WHERE c.id_pago=p.id_pago) ds
   JOIN public.pag_cuotas q USING(id_cuota)
 ) cuotas ON true
 LEFT JOIN LATERAL (SELECT s.modalidad FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 s WHERE s.id_pago=p.id_pago LIMIT 1) pre ON true
 LEFT JOIN LATERAL (
   SELECT v.motivo_rechazo FROM public.pag_vouchers v JOIN public.cfg_estados_voucher ev USING(id_estado_voucher)
   WHERE v.id_pago=p.id_pago AND v.activo AND ev.codigo='RECHAZADO' ORDER BY v.id_voucher DESC LIMIT 1
 ) vr ON true
 WHERE p.id_pago=p_pago AND p.monto>0 AND coalesce(re.id_persona,tit.id_persona) IS NOT NULL
 AND (
  (ep.codigo='REGISTRADO' AND EXISTS(SELECT 1 FROM public.pag_vouchers v JOIN public.cfg_estados_voucher ev USING(id_estado_voucher) WHERE v.id_pago=p.id_pago AND v.activo AND ev.codigo='PENDIENTE'))
  OR (ep.codigo='CONFIRMADO'
    AND (NOT EXISTS(SELECT 1 FROM public.pag_vouchers v WHERE v.id_pago=p.id_pago AND v.activo)
      OR EXISTS(SELECT 1 FROM public.pag_vouchers v JOIN public.cfg_estados_voucher ev USING(id_estado_voucher) WHERE v.id_pago=p.id_pago AND v.activo AND ev.codigo='APROBADO'))
    AND (p.id_reserva IS NOT NULL OR p.id_plan_pago IS NULL OR coalesce((SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo),0)>=p.monto))
  -- La cola de rechazo 220 conserva los rechazos de financiación; no duplicar.
  OR (ep.codigo='ANULADO' AND (p.id_plan_pago IS NULL OR p.id_reserva IS NOT NULL) AND p.fecha_confirmacion IS NULL AND EXISTS(SELECT 1 FROM public.pag_vouchers v JOIN public.cfg_estados_voucher ev USING(id_estado_voucher) WHERE v.id_pago=p.id_pago AND v.activo AND ev.codigo='RECHAZADO'))
 )
 ON CONFLICT(id_pago,evento) DO NOTHING;
END $$;

CREATE FUNCTION sgi_finanzas_privado.trg_encolar_correo_pago_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 IF TG_TABLE_NAME='pag_pagos' AND TG_OP='UPDATE' THEN
  IF OLD.id_estado_pago IS NOT DISTINCT FROM NEW.id_estado_pago THEN RETURN NEW; END IF;
 ELSIF TG_TABLE_NAME='pag_vouchers' AND TG_OP='UPDATE' THEN
  IF OLD.id_estado_voucher IS NOT DISTINCT FROM NEW.id_estado_voucher THEN RETURN NEW; END IF;
 ELSIF TG_TABLE_NAME='pag_aplicaciones_pago' THEN
  IF NOT NEW.activo THEN RETURN NEW; END IF;
 END IF;
 PERFORM sgi_finanzas_privado.fn_encolar_aviso_pago_v1(NEW.id_pago);
 RETURN NEW;
END $$;
-- Diferidos: el pago, voucher, relación contractual y aplicaciones ya existen al confirmar.
CREATE CONSTRAINT TRIGGER trg_correo_pago_estado_v1 AFTER INSERT OR UPDATE ON public.pag_pagos DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION sgi_finanzas_privado.trg_encolar_correo_pago_v1();
CREATE CONSTRAINT TRIGGER trg_correo_pago_voucher_v1 AFTER INSERT OR UPDATE ON public.pag_vouchers DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION sgi_finanzas_privado.trg_encolar_correo_pago_v1();
CREATE CONSTRAINT TRIGGER trg_correo_pago_aplicado_v1 AFTER INSERT OR UPDATE ON public.pag_aplicaciones_pago DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION sgi_finanzas_privado.trg_encolar_correo_pago_v1();

CREATE FUNCTION sgi_finanzas_privado.sp_reservar_correo_pago_v1()
RETURNS TABLE(id_aviso bigint,intento integer,evento text,destinatario text,nombre text,referencia text,codigo_pago text,proyecto text,lote text,concepto text,monto numeric,moneda text,fecha_operacion date,fecha_evento timestamptz,motivo text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 UPDATE sgi_finanzas_privado.avisos_correo_pago_v1 a SET estado='AGOTADO',finalizado_en=now(),ultimo_error='LIMITE_INTENTOS' WHERE a.estado='PENDIENTE' AND a.intentos>=6 AND a.intentar_en<=now();
 RETURN QUERY WITH candidato AS (
  SELECT a.id_aviso FROM sgi_finanzas_privado.avisos_correo_pago_v1 a
  WHERE a.estado='PENDIENTE' AND a.intentos<6 AND a.intentar_en<=now()
  -- Conserva el orden recibido antes de confirmado si ambos están listos.
  ORDER BY a.id_aviso LIMIT 1 FOR UPDATE SKIP LOCKED
 ), reservado AS (
  UPDATE sgi_finanzas_privado.avisos_correo_pago_v1 a SET intentos=a.intentos+1,intentar_en=now()+interval '15 minutes'
  FROM candidato c WHERE a.id_aviso=c.id_aviso RETURNING a.*
 )
 SELECT a.id_aviso,a.intentos,a.evento,contacto.valor::text,concat_ws(' ',pe.nombres,pe.apellido_paterno)::text,
 a.referencia,a.codigo_pago,a.proyecto,a.lote,a.concepto,a.monto,a.moneda,a.fecha_operacion,a.fecha_evento,a.motivo
 FROM reservado a LEFT JOIN public.core_personas pe ON pe.id_persona=a.id_persona AND pe.activo
 LEFT JOIN LATERAL (
  SELECT c.valor FROM public.core_personas_contactos c JOIN public.cfg_tipos_contacto t USING(id_tipo_contacto)
  WHERE pe.id_persona IS NOT NULL AND c.id_persona=a.id_persona AND t.codigo='EMAIL' AND t.activo AND c.principal AND c.verificado AND c.activo AND c.permite_notificaciones
  AND ((a.id_reserva IS NOT NULL AND EXISTS(SELECT 1 FROM public.ven_reservas re WHERE re.id_reserva=a.id_reserva AND re.id_persona=a.id_persona))
    OR (a.id_reserva IS NULL AND EXISTS(SELECT 1 FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente) WHERE vc.id_venta=a.id_venta AND cl.id_persona=a.id_persona AND cl.activo)))
  AND EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE p.id_pago=a.id_pago
   AND p.monto=a.monto AND (a.evento='RECIBIDO' OR (a.evento='CONFIRMADO' AND ep.codigo='CONFIRMADO') OR (a.evento='RECHAZADO' AND ep.codigo='ANULADO' AND p.fecha_confirmacion IS NULL)))
  ORDER BY c.id_persona_contacto DESC LIMIT 1
 ) contacto ON true;
END $$;
CREATE FUNCTION sgi_finanzas_privado.sp_finalizar_correo_pago_v1(p_aviso bigint,p_intento integer,p_resultado text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 IF p_resultado IS NULL OR p_resultado NOT IN ('ENVIADO','OMITIDO','FALLO') THEN RAISE EXCEPTION 'RESULTADO_INVALIDO'; END IF;
 UPDATE sgi_finanzas_privado.avisos_correo_pago_v1 a SET estado=CASE WHEN p_resultado='FALLO' AND a.intentos<6 THEN 'PENDIENTE' WHEN p_resultado='FALLO' THEN 'AGOTADO' ELSE p_resultado END,
 intentar_en=CASE WHEN p_resultado='FALLO' THEN now()+make_interval(mins=>5*a.intentos) ELSE a.intentar_en END,
 finalizado_en=CASE WHEN p_resultado='FALLO' AND a.intentos<6 THEN NULL ELSE now() END,
 ultimo_error=CASE WHEN p_resultado='FALLO' THEN 'ENVIO_FALLIDO' WHEN p_resultado='OMITIDO' THEN 'SIN_CORREO_AUTORIZADO_O_PAGO_NO_VIGENTE' ELSE NULL END
 WHERE a.id_aviso=p_aviso AND a.intentos=p_intento AND a.estado='PENDIENTE';
 RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_encolar_aviso_pago_v1(bigint),sgi_finanzas_privado.trg_encolar_correo_pago_v1(),sgi_finanzas_privado.sp_reservar_correo_pago_v1(),sgi_finanzas_privado.sp_finalizar_correo_pago_v1(bigint,integer,text) FROM PUBLIC,anon,authenticated,service_role,sgi_backend_user,sigi_app_user;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_reservar_correo_pago_v1(),sgi_finanzas_privado.sp_finalizar_correo_pago_v1(bigint,integer,text) TO sgi_backend_user,sigi_app_user;
COMMIT;
