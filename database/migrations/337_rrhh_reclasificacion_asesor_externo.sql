-- 337: corrección inicial de asesor mal clasificado como interno.
-- No reclasifica expedientes con historia económica ni modifica contratos/documentos.
BEGIN;
CREATE TABLE sgi_asesores_privado.rrhh_reclasificaciones_asesor(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_trabajador bigint NOT NULL REFERENCES public.rrhh_trabajadores(id_trabajador),
 id_asesor bigint NOT NULL REFERENCES public.com_asesores(id_asesor),
 id_contrato bigint NOT NULL REFERENCES rrhh_contratos_privado.contratos(id_contrato),
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 desde date NOT NULL, registrado_en timestamptz NOT NULL DEFAULT now(),
 anterior jsonb NOT NULL, nueva jsonb NOT NULL,
 motivo text NOT NULL CHECK(length(trim(motivo)) BETWEEN 20 AND 500),
 UNIQUE(id_trabajador)
);
ALTER TABLE sgi_asesores_privado.rrhh_reclasificaciones_asesor ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_asesores_privado.rrhh_reclasificaciones_asesor FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;

CREATE OR REPLACE FUNCTION public.sp_rrhh_remuneraciones_listar_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE hoy date:=rrhh_contratos_privado.hoy();
BEGIN
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,NULL);
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'hr.view'),false) THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Sin permiso de expediente.'; END IF;
 RETURN coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.nombre,x."idTrabajador") FROM (
  SELECT t.id_trabajador "idTrabajador",t.codigo,concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) nombre,
   ca.codigo cargo,v.codigo vinculo,ta.codigo "tipoAsesor",a.id_asesor "idAsesor",t.id_horario "idHorario",rrhh_contratos_privado.vigente(t.id_trabajador,hoy) "contratoVigente",
   (t.id_persona<>(SELECT u.id_persona FROM public.seg_usuarios u WHERE u.id_usuario=p_actor)) "otroTrabajador",
   (SELECT jsonb_build_object('desde',ce.desde,'contado',ce.tasa_contado,'financiada',ce.tasa_financiada) FROM sgi_asesores_privado.condiciones_externas ce WHERE ce.id_asesor=a.id_asesor AND ce.desde<=hoy ORDER BY ce.desde DESC LIMIT 1) "comisionExterna",
  coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id_condicion,'desde',c.desde,'modalidad',c.esquema,'monto',c.sueldo_mensual,'moneda',trim(m.codigo),'idHorario',c.id_horario,'motivo',c.motivo,'responsable',concat_ws(' ',rp.nombres,rp.apellido_paterno,rp.apellido_materno)) ORDER BY c.desde DESC,c.id_condicion DESC)
    FROM sgi_asesores_privado.condiciones_laborales c JOIN public.cfg_monedas m USING(id_moneda)
    LEFT JOIN public.seg_usuarios ru ON ru.id_usuario=c.generado_por LEFT JOIN public.core_personas rp ON rp.id_persona=ru.id_persona
    WHERE c.id_trabajador=t.id_trabajador),'[]'::jsonb) historial
  FROM public.rrhh_trabajadores t JOIN public.core_personas p USING(id_persona)
  JOIN public.rrhh_cargos ca USING(id_cargo) JOIN public.cfg_tipos_vinculo_laboral v USING(id_tipo_vinculo_laboral)
  JOIN public.cfg_estados_trabajador e USING(id_estado_trabajador)
  LEFT JOIN public.com_asesores a ON a.id_persona=t.id_persona LEFT JOIN public.cfg_tipos_asesor ta USING(id_tipo_asesor)
  WHERE e.codigo='ACTIVO' AND e.activo AND t.fecha_ingreso<=hoy AND (t.fecha_cese IS NULL OR t.fecha_cese>=hoy)
 ) x),'[]'::jsonb);
END $$;

CREATE FUNCTION public.sp_rrhh_reclasificar_externo_v1(p_actor bigint,p_trabajador bigint,p_asesor bigint,p_desde date,p_contado numeric,p_financiada numeric,p_contrato_confirmado boolean,p_motivo text) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE hoy date:=rrhh_contratos_privado.hoy(); t public.rrhh_trabajadores%ROWTYPE; a public.com_asesores%ROWTYPE;
 tipo integer; vinculo integer; contrato bigint; nueva bigint; registro bigint; anterior jsonb;
BEGIN
 IF p_trabajador IS NULL OR p_asesor IS NULL OR p_desde IS DISTINCT FROM hoy OR p_contrato_confirmado IS DISTINCT FROM true
 OR p_contado IS NULL OR p_financiada IS NULL OR p_contado NOT BETWEEN 0 AND 100 OR p_financiada NOT BETWEEN 0 AND 100 OR scale(p_contado)>4 OR scale(p_financiada)>4
 OR length(trim(coalesce(p_motivo,''))) NOT BETWEEN 20 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Confirme el acuerdo de servicios, tasas y sustento.'; END IF;
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,p_trabajador);
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure',p_asesor);
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'hr.edit'),false) OR NOT EXISTS(SELECT 1 FROM public.seg_usuarios_roles ur JOIN public.seg_roles r USING(id_rol) WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo AND r.codigo='GERENCIA') THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Solo Gerencia puede corregir la clasificación.'; END IF;
 LOCK TABLE public.ven_contratos,public.com_ventas_asesores IN SHARE MODE NOWAIT;
 SELECT x.* INTO a FROM public.com_asesores x JOIN public.rrhh_trabajadores w USING(id_persona) WHERE x.id_asesor=p_asesor AND w.id_trabajador=p_trabajador FOR UPDATE OF x;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.cfg_tipos_asesor WHERE id_tipo_asesor=a.id_tipo_asesor AND codigo='INTERNO') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La ficha comercial cambió o no es interna.'; END IF;
 SELECT w.* INTO t FROM public.rrhh_trabajadores w JOIN public.cfg_estados_trabajador e USING(id_estado_trabajador) WHERE w.id_trabajador=p_trabajador AND e.codigo='ACTIVO' AND e.activo FOR UPDATE OF w;
 IF NOT FOUND OR t.fecha_ingreso>hoy OR (t.fecha_cese IS NOT NULL AND t.fecha_cese<hoy) OR NOT EXISTS(SELECT 1 FROM public.rrhh_cargos WHERE id_cargo=t.id_cargo AND codigo='ASESOR_INMOBILIARIO') OR NOT rrhh_contratos_privado.vigente(p_trabajador,hoy) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Expediente o contrato no vigente.'; END IF;
 SELECT min(id_contrato) INTO contrato FROM rrhh_contratos_privado.contratos WHERE id_trabajador=p_trabajador AND fecha_inicio<=hoy AND (fecha_fin IS NULL OR fecha_fin>=hoy) AND (fecha_terminacion IS NULL OR fecha_terminacion>hoy) HAVING count(*)=1;
 IF contrato IS NULL THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Debe existir un único acuerdo vigente.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales WHERE id_trabajador=p_trabajador OR id_asesor=p_asesor)
 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_externas WHERE id_asesor=p_asesor)
 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.altas_externas WHERE id_asesor=p_asesor)
 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas WHERE id_trabajador=p_trabajador)
 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias WHERE id_trabajador=p_trabajador)
 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_trabajador=p_trabajador)
 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.incidencias_laborales WHERE id_trabajador=p_trabajador)
 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.bonos WHERE id_trabajador=p_trabajador OR id_asesor=p_asesor)
 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones WHERE id_trabajador=p_trabajador OR id_asesor=p_asesor)
 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones WHERE id_trabajador=p_trabajador OR id_asesor=p_asesor)
 OR EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN public.com_comisiones c USING(id_venta_asesor) WHERE va.id_asesor=p_asesor)
 OR EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN public.ven_contratos c USING(id_venta) WHERE va.id_asesor=p_asesor AND c.fecha_firma IS NOT NULL)
 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Existe historial económico o venta firmada. Requiere una transición especializada.'; END IF;
 SELECT id_tipo_asesor INTO STRICT tipo FROM public.cfg_tipos_asesor WHERE codigo='EXTERNO';
 SELECT id_tipo_vinculo_laboral INTO STRICT vinculo FROM public.cfg_tipos_vinculo_laboral WHERE codigo='SERVICIOS';
 anterior:=jsonb_build_object('tipoAsesor',a.id_tipo_asesor,'vinculo',t.id_tipo_vinculo_laboral,'horario',t.id_horario);
 nueva:=sgi_asesores_privado.insertar_condicion_vinculo_rrhh(p_actor,p_trabajador,hoy,NULL,vinculo,p_motivo,jsonb_build_object('modalidad','SOLO_COMISION','monto',0,'jornada',NULL));
 UPDATE public.rrhh_trabajadores SET id_horario=NULL,id_tipo_vinculo_laboral=vinculo WHERE id_trabajador=p_trabajador;
 UPDATE public.com_asesores SET id_tipo_asesor=tipo WHERE id_asesor=p_asesor;
 INSERT INTO sgi_asesores_privado.altas_externas(id_asesor,registrado_por,motivo) VALUES(p_asesor,p_actor,trim(p_motivo));
 INSERT INTO sgi_asesores_privado.condiciones_externas(id_asesor,desde,tasa_contado,tasa_financiada,generado_por,motivo) VALUES(p_asesor,hoy,p_contado,p_financiada,p_actor,trim(p_motivo));
 INSERT INTO sgi_asesores_privado.rrhh_reclasificaciones_asesor(id_trabajador,id_asesor,id_contrato,actor,desde,anterior,nueva,motivo)
 VALUES(p_trabajador,p_asesor,contrato,p_actor,hoy,anterior,jsonb_build_object('tipoAsesor',tipo,'vinculo',vinculo,'horario',NULL,'idCondicion',nueva,'contado',p_contado,'financiada',p_financiada),trim(p_motivo)) RETURNING id INTO registro;
 RETURN jsonb_build_object('id',registro,'idTrabajador',p_trabajador,'idAsesor',p_asesor,'idCondicion',nueva);
EXCEPTION WHEN lock_not_available THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Hay operaciones comerciales en curso. Vuelva a intentar.';
END $$;

-- El perfil externo no admite una condición laboral distinta de solo comisión por el flujo normal.
CREATE FUNCTION sgi_asesores_privado.guard_condicion_externo_rrhh() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 IF NEW.esquema<>'SOLO_COMISION' AND EXISTS(SELECT 1 FROM public.rrhh_trabajadores w JOIN public.com_asesores a USING(id_persona) JOIN public.cfg_tipos_asesor ta USING(id_tipo_asesor) WHERE w.id_trabajador=NEW.id_trabajador AND ta.codigo='EXTERNO') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|El asesor externo requiere revisión de clasificación; no asigne sueldo ni jornada.'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_rrhh_guard_externo BEFORE INSERT OR UPDATE ON sgi_asesores_privado.condiciones_laborales FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_condicion_externo_rrhh();
REVOKE ALL ON FUNCTION sgi_asesores_privado.guard_condicion_externo_rrhh() FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
REVOKE ALL ON FUNCTION public.sp_rrhh_reclasificar_externo_v1(bigint,bigint,bigint,date,numeric,numeric,boolean,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_rrhh_reclasificar_externo_v1(bigint,bigint,bigint,date,numeric,numeric,boolean,text) TO sigi_app_user,sgi_backend_user;
COMMIT;
