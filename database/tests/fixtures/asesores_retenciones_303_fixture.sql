-- Extra synthetic adapters for integration of retentions, no production data.
ALTER TABLE public.crm_solicitudes_anulacion ADD COLUMN id_reserva bigint,ADD COLUMN version integer DEFAULT 1,ADD COLUMN categoria_motivo text DEFAULT 'DESISTIMIENTO_CLIENTE';
CREATE TABLE public.seg_mfa_comercial(accion text CONSTRAINT seg_mfa_comercial_accion_check CHECK(accion IN ('ASESOR_SEDE')));
ALTER TABLE sgi_asesores_privado.anulaciones_eventos ADD CONSTRAINT anulaciones_eventos_evento_check CHECK(evento IN ('BLOQUEO','RECHAZADA','CANCELADA','ANULACION_ECONOMICA','REVISION_DESEMBOLSO','RECUPERACION_POR_EVALUAR'));
CREATE TABLE public.ven_contratos(id_contrato bigint PRIMARY KEY,id_venta bigint NOT NULL,fecha_firma date);
CREATE TABLE public.crm_anulaciones_liquidaciones(id_solicitud bigint PRIMARY KEY,recibido numeric,devolucion numeric,retencion numeric,moneda text,sustento text,huella text,id_revisor bigint,fecha timestamptz DEFAULT now(),version_expediente integer);
CREATE TABLE public.crm_anulaciones_revisiones(id_revision bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,id_solicitud bigint,tipo_revision text,resultado text,referencia_evidencia text,version_solicitud integer,id_usuario_revisor bigint,fecha_revision timestamptz DEFAULT now());
ALTER TABLE public.crm_anulaciones_regularizacion ADD COLUMN id_solicitud bigint UNIQUE,ADD COLUMN fecha_cierre timestamptz,ADD COLUMN id_movimiento bigint;
INSERT INTO public.fin_categorias VALUES(4,1,'DEVOLUCION_ANULACION',true);
CREATE TABLE sgi_asesores_privado.retenciones_ci_cobros(importe numeric NOT NULL);
INSERT INTO sgi_asesores_privado.retenciones_ci_cobros VALUES(10000);
CREATE FUNCTION public.fn_usuario_tiene_permiso_seguridad(bigint,varchar) RETURNS boolean LANGUAGE sql AS $$ SELECT ($1=1 AND $2 IN ('annulments.view','annulments.approve','finance.view')) OR ($1=3 AND $2 IN ('annulments.view','annulments.review_finance','finance.view')) OR ($1=4 AND $2 IN ('annulments.view','annulments.review_legal')) $$;
CREATE FUNCTION public.fn_crm_puede_consultar_operacion_anulacion_v1(bigint,varchar,bigint) RETURNS boolean LANGUAGE sql AS $$ SELECT $1 IN (1,3,4) AND $3=100 $$;
CREATE FUNCTION public.fn_crm_resumen_financiero_anulacion_v1(varchar,bigint) RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_object('importeConfirmado',importe,'importeConciliado',importe,'importeEnRevision',0,'declaracionesPendientes',0,'desglosesPendientes',0,'moneda','PEN','huella',md5(importe::text)) FROM sgi_asesores_privado.retenciones_ci_cobros $$;
-- Adapter for the existing commercial workflow; the real advisor payout and cancellation triggers are loaded.
CREATE FUNCTION public.sp_crm_enviar_evaluacion_financiera_anulacion_v1(bigint,bigint,integer,varchar,numeric,numeric,text) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
 IF $1<>3 OR $4<>'CONFORME' OR NOT EXISTS(SELECT 1 FROM public.crm_solicitudes_anulacion WHERE id_solicitud=$2 AND version=$3 AND estado='PENDIENTE_FINANZAS') THEN RAISE EXCEPTION 'DENEGADO|Fixture invalid'; END IF;
 INSERT INTO public.crm_anulaciones_liquidaciones(id_solicitud,recibido,devolucion,retencion,moneda,sustento,huella,id_revisor,version_expediente) VALUES($2,$5+$6,$5,$6,'PEN',$7,public.fn_crm_resumen_financiero_anulacion_v1('VENTA',100)->>'huella',$1,$3+1);
 UPDATE public.crm_solicitudes_anulacion SET version=version+1 WHERE id_solicitud=$2;
 INSERT INTO public.crm_anulaciones_revisiones(id_solicitud,tipo_revision,resultado,version_solicitud,id_usuario_revisor) VALUES($2,'FINANCIERA','CONFORME',$3+1,$1);
 UPDATE public.crm_solicitudes_anulacion SET estado='PENDIENTE_LEGAL',version=version+1 WHERE id_solicitud=$2;
 RETURN jsonb_build_object('success',true,'version',$3+2);
END $$;
CREATE FUNCTION public.sp_portal_cliente_lotes_contratos_v1(bigint) RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_object('items',CASE WHEN $1=4 THEN jsonb_build_array(jsonb_build_object('idVenta',100,'esTitular',true)) WHEN $1=2 THEN jsonb_build_array(jsonb_build_object('idVenta',100,'esTitular',false)) ELSE '[]'::jsonb END) $$;
