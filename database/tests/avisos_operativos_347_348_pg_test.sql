\set ON_ERROR_STOP on
CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE sigi_app_user; CREATE ROLE sgi_backend_user; CREATE ROLE service_role;
CREATE SCHEMA sgi_finanzas_privado;
CREATE TABLE public.cfg_estados_usuario(id_estado_usuario integer PRIMARY KEY,codigo text);
CREATE TABLE public.seg_usuarios(id_usuario bigint PRIMARY KEY,id_persona bigint,id_estado_usuario integer);
CREATE TABLE public.seg_roles(id_rol integer PRIMARY KEY,codigo text,activo boolean DEFAULT true);
CREATE TABLE public.seg_usuarios_roles(id_usuario bigint,id_rol integer,activo boolean DEFAULT true,fecha_revocacion timestamptz);
CREATE TABLE public.test_permisos(id_usuario bigint,codigo text);
CREATE FUNCTION public.fn_usuario_tiene_permiso_seguridad(bigint,varchar) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT EXISTS(SELECT 1 FROM public.test_permisos WHERE id_usuario=$1 AND codigo=$2) $$;
CREATE FUNCTION public.fn_crm_puede_consultar_prospecto(bigint,bigint) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;
CREATE TABLE public.cfg_tipos_notificacion(id_tipo_notificacion integer PRIMARY KEY,codigo text,activo boolean);
CREATE TABLE public.not_notificaciones(id_notificacion bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,id_persona bigint,id_tipo_notificacion integer,titulo text,mensaje text,url_destino text,referencia_modulo text,referencia_entidad text,referencia_id text,clave_deduplicacion text UNIQUE,fecha_generacion timestamptz,fecha_expiracion timestamptz,activo boolean DEFAULT true);
CREATE TABLE public.com_asesores(id_asesor bigint,id_persona bigint);
CREATE TABLE public.crm_prospectos(id_prospecto bigint,id_persona bigint);
CREATE TABLE public.com_asignaciones_prospecto(id_prospecto bigint,id_asesor bigint,fecha_fin timestamptz);
CREATE TABLE public.crm_solicitudes_retroceso_etapa(id_solicitud bigint,id_usuario_solicitante bigint,id_asesor_solicitante bigint,estado text,fecha_solicitud timestamptz DEFAULT now(),observacion_revision text,fecha_resolucion timestamptz);
CREATE TABLE public.ven_ventas(id_venta bigint,codigo text,id_usuario_registro bigint);
CREATE TABLE public.ven_reservas(id_reserva bigint,codigo text,id_usuario_registro bigint,id_persona bigint);
CREATE TABLE public.com_ventas_asesores(id_venta bigint,id_asesor bigint);
CREATE TABLE public.crm_clientes(id_cliente bigint,id_persona bigint);
CREATE TABLE public.ven_ventas_clientes(id_venta bigint,id_cliente bigint);
CREATE TABLE public.pag_pagos(id_pago bigint,id_venta bigint,id_reserva bigint,id_usuario_registro bigint);
CREATE TABLE public.cfg_estados_voucher(id_estado_voucher integer,codigo text);
CREATE TABLE public.pag_vouchers(id_voucher bigint,id_pago bigint,id_estado_voucher integer,activo boolean DEFAULT true,fecha_carga timestamptz DEFAULT now(),fecha_validacion timestamptz);
CREATE TABLE public.ven_ventas_comprobantes(id_comprobante bigint,id_venta bigint,estado_revision text,fecha_carga timestamptz DEFAULT now());
CREATE TABLE public.cfg_estados_movimiento_financiero(id_estado_movimiento_financiero integer,codigo text);
CREATE TABLE public.fin_movimientos(id_movimiento bigint,id_pago bigint,id_estado_movimiento_financiero integer,id_usuario_registro bigint);
CREATE TABLE sgi_finanzas_privado.venta_observaciones_v1(id_observacion uuid,id_venta bigint,observado_en timestamptz);
CREATE TABLE sgi_finanzas_privado.separacion_observaciones_v1(id_voucher bigint,id_reserva bigint,fecha timestamptz);
CREATE TABLE sgi_finanzas_privado.voucher_observaciones_portal_v1(id_observacion uuid,id_pago bigint,observado_en timestamptz);
CREATE FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT '{"items":[]}'::jsonb $$;
CREATE FUNCTION public.sp_portal_cliente_alertas_v1(bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT '{"items":[]}'::jsonb $$;
INSERT INTO public.cfg_estados_usuario VALUES(1,'ACTIVO'),(2,'INACTIVO');
INSERT INTO public.seg_usuarios VALUES(1,11,1),(2,22,1),(3,33,1),(4,44,1),(5,55,1),(6,66,1),(7,77,2);
INSERT INTO public.seg_roles VALUES(1,'ASESOR',true),(2,'SUPERVISOR_COMERCIAL',true),(3,'FINANZAS',true),(4,'CLIENTE',true),(5,'GERENCIA',true);
INSERT INTO public.seg_usuarios_roles(id_usuario,id_rol) VALUES(1,1),(2,2),(3,3),(4,4),(5,5),(6,1),(7,3);
INSERT INTO public.test_permisos VALUES(1,'crm.view'),(1,'sales.view'),(2,'crm.view'),(2,'crm.approve_stage_change'),(2,'crm.scope_all'),(3,'finance.view'),(3,'finance.edit'),(3,'financing.view'),(5,'crm.view'),(5,'crm.scope_all'),(5,'crm.approve_stage_change'),(6,'sales.view'),(7,'finance.view'),(7,'finance.edit');
INSERT INTO public.cfg_tipos_notificacion VALUES(1,'GENERAL',true);
INSERT INTO public.com_asesores VALUES(1,11),(6,66);
INSERT INTO public.crm_prospectos VALUES(1,44);
INSERT INTO public.com_asignaciones_prospecto VALUES(1,1,NULL);
INSERT INTO public.ven_ventas VALUES(1,'VENTA-1',1);
INSERT INTO public.ven_reservas VALUES(1,'SEP-1',1,44);
INSERT INTO public.com_ventas_asesores VALUES(1,1);
INSERT INTO public.crm_clientes VALUES(1,44);
INSERT INTO public.ven_ventas_clientes VALUES(1,1);
INSERT INTO public.pag_pagos VALUES(1,NULL,1,1),(2,1,NULL,1);
INSERT INTO public.cfg_estados_voucher VALUES(1,'PENDIENTE'),(2,'APROBADO'),(3,'RECHAZADO');
INSERT INTO public.cfg_estados_movimiento_financiero VALUES(1,'PENDIENTE'),(2,'CONFIRMADO'),(3,'ANULADO');
\ir ../migrations/347_avisos_operativos_persistentes.sql
INSERT INTO public.crm_solicitudes_retroceso_etapa(id_solicitud,id_usuario_solicitante,id_asesor_solicitante,estado) VALUES(1,1,1,'PENDIENTE'),(2,1,1,'PENDIENTE');
UPDATE public.crm_solicitudes_retroceso_etapa SET estado='APROBADA',fecha_resolucion=now() WHERE id_solicitud=1;
UPDATE public.crm_solicitudes_retroceso_etapa SET estado='RECHAZADA',fecha_resolucion=now() WHERE id_solicitud=2;
INSERT INTO public.pag_vouchers(id_voucher,id_pago,id_estado_voucher) VALUES(1,1,1),(2,2,1);
UPDATE public.pag_vouchers SET id_estado_voucher=2,fecha_validacion=now() WHERE id_voucher=1;
UPDATE public.pag_vouchers SET id_estado_voucher=3,fecha_validacion=now() WHERE id_voucher=2;
INSERT INTO public.ven_ventas_comprobantes(id_comprobante,id_venta,estado_revision) VALUES(1,1,'PENDIENTE');
UPDATE public.ven_ventas_comprobantes SET estado_revision='APROBADO' WHERE id_comprobante=1;
INSERT INTO public.fin_movimientos VALUES(1,NULL,1,3);
UPDATE public.fin_movimientos SET id_estado_movimiento_financiero=2 WHERE id_movimiento=1;
INSERT INTO sgi_finanzas_privado.venta_observaciones_v1 VALUES('00000000-0000-0000-0000-000000000001',1,now());
INSERT INTO sgi_finanzas_privado.separacion_observaciones_v1 VALUES(1,1,now());
INSERT INTO sgi_finanzas_privado.voucher_observaciones_portal_v1 VALUES('00000000-0000-0000-0000-000000000002',2,now());
SELECT public.sp_backoffice_avisos_marcar_v1(1,'["evento:1","evento:1"]');
DO $$
BEGIN
 IF (SELECT count(*) FROM public.not_notificaciones WHERE id_persona=22 AND referencia_id LIKE 'retroceso:%:PENDIENTE')<>2 THEN RAISE EXCEPTION 'FAIL supervisor'; END IF;
 IF (SELECT count(*) FROM public.not_notificaciones WHERE id_persona=11 AND referencia_id LIKE 'retroceso:%')<>2 THEN RAISE EXCEPTION 'FAIL asesor retroceso'; END IF;
 IF (SELECT count(*) FROM public.not_notificaciones WHERE id_persona=33 AND referencia_id LIKE '%:PENDIENTE')<>4 THEN RAISE EXCEPTION 'FAIL finanzas pendientes'; END IF;
 IF (SELECT count(*) FROM public.not_notificaciones WHERE id_persona=44 AND referencia_modulo='AVISOS_PORTAL')<>6 THEN RAISE EXCEPTION 'FAIL cliente decisiones'; END IF;
 IF EXISTS(SELECT 1 FROM public.not_notificaciones WHERE id_persona IN(66,77)) THEN RAISE EXCEPTION 'FAIL destinatario ajeno/inactivo'; END IF;
 IF jsonb_array_length(public.sp_backoffice_avisos_lecturas_v1(1)->'ids')<>1 OR jsonb_array_length(public.sp_backoffice_avisos_lecturas_v1(2)->'ids')<>0 THEN RAISE EXCEPTION 'FAIL lecturas'; END IF;
 IF jsonb_array_length(public.sp_portal_cliente_alertas_v1(4)->'items')<>6 THEN RAISE EXCEPTION 'FAIL campana portal'; END IF;
 IF jsonb_array_length(public.sp_crm_avisos_comerciales_v1(3)->'items')<>5 THEN RAISE EXCEPTION 'FAIL campana finanzas'; END IF;
 IF has_function_privilege('anon','public.sp_backoffice_avisos_marcar_v1(bigint,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'FAIL permiso publico'; END IF;
END $$;
-- Contratos mínimos para comprobar el parche de permisos de 348 sin usar datos reales.
CREATE FUNCTION public.fn_crm_puede_consultar_venta_v1(p_actor bigint,p_venta bigint) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT p_actor=1 AND p_venta=1 $$;
CREATE FUNCTION public.sp_crm_saldo_venta_v1(p_actor bigint,p_venta bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER AS $$ BEGIN IF NOT COALESCE(public.fn_crm_puede_consultar_venta_v1(p_actor,p_venta),false) THEN RAISE EXCEPTION 'DENEGADO'; END IF; RETURN '{}'::jsonb; END $$;
CREATE FUNCTION public.sp_crm_cronograma_venta_v3(p_actor bigint,p_venta bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER AS $$ BEGIN IF NOT COALESCE(public.fn_crm_puede_consultar_venta_v1(p_actor,p_venta),false) THEN RAISE EXCEPTION 'DENEGADO'; END IF; RETURN '{}'::jsonb; END $$;
CREATE FUNCTION public.sp_fin_alertas_cuotas_v1(p_actor bigint,p_tipo varchar,p_pagina integer,p_tamano integer) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER AS $$ BEGIN IF NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(
        p_actor,'sales.view'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO'; END IF; RETURN to_jsonb(public.fn_crm_puede_consultar_venta_v1(p_actor,1)); END $$;
CREATE FUNCTION public.sp_fin_cartera_backoffice_v3(p_actor bigint,p_vista text,p_busqueda text,p_pagina integer,p_tamano integer,p_desde timestamptz,p_hasta_exclusivo timestamptz,p_proyecto text,p_lote text,p_estado text,p_tabla_desde date,p_tabla_hasta date) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER AS $$ BEGIN IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.view'::varchar),false) OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'financing.view'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO'; END IF; RETURN to_jsonb(public.fn_crm_puede_consultar_venta_v1(p_actor,1)); END $$;
\ir ../migrations/348_financiamiento_permiso_independiente.sql
DO $$ BEGIN
 IF NOT sgi_avisos_privado.puede_consultar_venta_financiera(3,1) OR sgi_avisos_privado.puede_consultar_venta_financiera(3,999) OR sgi_avisos_privado.puede_consultar_venta_financiera(6,1) OR public.fn_crm_puede_consultar_venta_v1(3,1) THEN RAISE EXCEPTION 'FAIL alcance'; END IF;
 IF public.sp_fin_alertas_cuotas_v1(3,'TODAS',1,20) <> 'true'::jsonb OR public.sp_fin_cartera_backoffice_v3(3,'PLANES','',1,20,now(),now()+interval '1 day','','','',NULL,NULL)<>'true'::jsonb THEN RAISE EXCEPTION 'FAIL permiso cartera'; END IF;
 PERFORM public.sp_crm_saldo_venta_v1(3,1); PERFORM public.sp_crm_cronograma_venta_v3(3,1);
END $$;
