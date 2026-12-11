-- 328: alta integrada y fuente única de remuneración por trabajador.
-- Cambio de contrato de API: desplegar únicamente con el nuevo Backoffice.
BEGIN;
ALTER TABLE sgi_asesores_privado.condiciones_laborales
 ALTER COLUMN id_asesor DROP NOT NULL,
 ALTER COLUMN id_horario DROP NOT NULL,
 DROP CONSTRAINT condiciones_laborales_sueldo_mensual_check,
 DROP CONSTRAINT condiciones_esquema_v2,
 ADD CONSTRAINT condiciones_trabajador_desde_unico UNIQUE(id_trabajador,desde),
 ADD CONSTRAINT condiciones_remuneracion_v3 CHECK(
  (esquema IN ('GENERAL','SUELDO_FIJO') AND sueldo_mensual>0 AND id_horario IS NOT NULL AND tasa_contado IS NULL AND tasa_financiada IS NULL)
  OR (esquema='PERSONALIZADA' AND sueldo_mensual>0 AND id_horario IS NOT NULL AND tasa_contado IS NOT NULL AND tasa_financiada IS NOT NULL AND tasa_contado BETWEEN 0 AND 100 AND tasa_financiada BETWEEN 0 AND 100)
  OR (esquema='SOLO_COMISION' AND sueldo_mensual=0 AND id_horario IS NULL AND tasa_contado IS NULL AND tasa_financiada IS NULL)
  OR (esquema='HONORARIOS_FIJOS' AND sueldo_mensual>0 AND id_horario IS NULL AND tasa_contado IS NULL AND tasa_financiada IS NULL)
 );
ALTER TABLE sgi_asesores_privado.jornadas ALTER COLUMN id_asesor DROP NOT NULL,
 ADD COLUMN id_trabajador bigint REFERENCES public.rrhh_trabajadores(id_trabajador);
UPDATE sgi_asesores_privado.jornadas j SET id_trabajador=c.id_trabajador
 FROM sgi_asesores_privado.condiciones_laborales c WHERE c.id_condicion=j.id_condicion;
ALTER TABLE sgi_asesores_privado.jornadas ALTER COLUMN id_trabajador SET NOT NULL,
 ADD CONSTRAINT jornadas_trabajador_desde_unico UNIQUE(id_trabajador,desde);

CREATE FUNCTION sgi_asesores_privado.identidad_jornada_rrhh() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,public,pg_temp AS $$
 DECLARE c sgi_asesores_privado.condiciones_laborales%ROWTYPE;
 BEGIN
 SELECT * INTO STRICT c FROM sgi_asesores_privado.condiciones_laborales WHERE id_condicion=NEW.id_condicion;
 IF c.esquema IN ('SOLO_COMISION','HONORARIOS_FIJOS') OR c.id_horario IS NULL
 OR (NEW.id_trabajador IS NOT NULL AND NEW.id_trabajador<>c.id_trabajador)
 OR NEW.id_asesor IS DISTINCT FROM c.id_asesor THEN RAISE EXCEPTION 'RRHH_JORNADA_INCOMPATIBLE'; END IF;
 NEW.id_trabajador:=c.id_trabajador; RETURN NEW;
 END $$;
CREATE TRIGGER trg_jornada_identidad_rrhh BEFORE INSERT OR UPDATE OF id_condicion,id_trabajador,id_asesor
 ON sgi_asesores_privado.jornadas FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.identidad_jornada_rrhh();

-- Cobertura real por fecha, sin depender del estado actual del usuario.
-- Se utiliza para impedir que un vencimiento borre remuneraciones ya ganadas.
CREATE FUNCTION rrhh_contratos_privado.dias_cubiertos(p_trabajador bigint,p_desde date,p_hasta date) RETURNS integer
 LANGUAGE sql STABLE SET search_path=pg_catalog,public,pg_temp AS $$
 SELECT count(*)::integer FROM generate_series(p_desde::timestamp,p_hasta::timestamp,interval '1 day') d
 WHERE rrhh_contratos_privado.vigente(p_trabajador,d::date)
 $$;

CREATE FUNCTION sgi_asesores_privado.alta_condicion_rrhh(p_actor bigint,p_trabajador bigint,p_datos jsonb) RETURNS void
 LANGUAGE plpgsql SET search_path=pg_catalog,public,pg_temp AS $$
 DECLARE t public.rrhh_trabajadores%ROWTYPE; v text; cargo text; esquema text; monto numeric; moneda integer;
 c bigint; asesor bigint; j jsonb; mins integer[]; entradas integer[]; salidas integer[]; pausas integer[]; divisor integer;
 BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'hr.create'),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'advisors.labor_configure'),false)
 THEN RAISE EXCEPTION 'RRHH_DENEGADO|El alta económica requiere autorización laboral.'; END IF;
 SELECT * INTO STRICT t FROM public.rrhh_trabajadores WHERE id_trabajador=p_trabajador;
 SELECT codigo INTO v FROM public.cfg_tipos_vinculo_laboral WHERE id_tipo_vinculo_laboral=t.id_tipo_vinculo_laboral;
 SELECT codigo INTO cargo FROM public.rrhh_cargos WHERE id_cargo=t.id_cargo;
 esquema:=p_datos->>'modalidad'; j:=p_datos->'jornada';
 IF jsonb_typeof(p_datos) IS DISTINCT FROM 'object' OR esquema IS NULL OR esquema NOT IN ('SUELDO_FIJO','SOLO_COMISION','HONORARIOS_FIJOS')
 OR (esquema='SOLO_COMISION' AND (cargo IS DISTINCT FROM 'ASESOR_INMOBILIARIO' OR v IS DISTINCT FROM 'SERVICIOS'))
 OR (esquema='HONORARIOS_FIJOS' AND v IS DISTINCT FROM 'SERVICIOS')
 OR (esquema='SUELDO_FIJO' AND v NOT IN ('PLANILLA','PRACTICAS'))
 THEN RAISE EXCEPTION 'RRHH_DATOS_INVALIDOS|Modalidad económica incompatible con el vínculo.'; END IF;
 IF coalesce(p_datos->>'monto','') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' THEN RAISE EXCEPTION 'RRHH_DATOS_INVALIDOS|Importe inválido.'; END IF;
 monto:=(p_datos->>'monto')::numeric;
 IF (esquema='SOLO_COMISION' AND monto<>0) OR (esquema<>'SOLO_COMISION' AND monto<=0)
 OR (esquema='SUELDO_FIJO' AND (t.id_horario IS NULL OR jsonb_typeof(j) IS DISTINCT FROM 'object'))
 OR (esquema<>'SUELDO_FIJO' AND (t.id_horario IS NOT NULL OR coalesce(jsonb_typeof(j),'null')<>'null'))
 THEN RAISE EXCEPTION 'RRHH_DATOS_INVALIDOS|Revisa remuneración, modalidad y jornada.'; END IF;
 IF esquema='SUELDO_FIJO' THEN
  SELECT array_agg(x::integer ORDER BY n) INTO mins FROM jsonb_array_elements_text(j->'minutos') WITH ORDINALITY z(x,n);
  SELECT array_agg(x::integer ORDER BY n) INTO entradas FROM jsonb_array_elements_text(j->'entradas') WITH ORDINALITY z(x,n);
  SELECT array_agg(x::integer ORDER BY n) INTO salidas FROM jsonb_array_elements_text(j->'salidas') WITH ORDINALITY z(x,n);
  SELECT array_agg(x::integer ORDER BY n) INTO pausas FROM jsonb_array_elements_text(j->'pausas') WITH ORDINALITY z(x,n);
  divisor:=(j->>'divisor')::integer;
  IF divisor IS NULL OR divisor NOT BETWEEN 1 AND 31 OR NOT sgi_asesores_privado.horario_jornada_valido(mins,entradas,salidas,pausas)
  THEN RAISE EXCEPTION 'RRHH_DATOS_INVALIDOS|Jornada semanal inválida.'; END IF;
 END IF;
 SELECT id_moneda INTO STRICT moneda FROM public.cfg_monedas WHERE trim(codigo)='PEN' AND activo;
 IF esquema='SUELDO_FIJO' THEN SELECT id_asesor INTO asesor FROM public.com_asesores WHERE id_persona=t.id_persona; END IF;
 INSERT INTO sgi_asesores_privado.condiciones_laborales(id_asesor,id_trabajador,desde,sueldo_mensual,id_moneda,id_horario,id_tipo_vinculo,generado_por,motivo,esquema)
 VALUES(asesor,p_trabajador,t.fecha_ingreso,monto,moneda,t.id_horario,t.id_tipo_vinculo_laboral,p_actor,'Condición inicial registrada en el alta',esquema) RETURNING id_condicion INTO c;
 IF esquema='SUELDO_FIJO' THEN
 INSERT INTO sgi_asesores_privado.jornadas(id_asesor,id_trabajador,id_condicion,desde,minutos,entradas,salidas,pausas,divisor_dias,motivo,actor,origen)
 VALUES(asesor,p_trabajador,c,t.fecha_ingreso,mins,entradas,salidas,pausas,divisor,'Jornada inicial registrada en el alta',p_actor,'INDIVIDUAL');
 END IF;
 END $$;

-- Mantener los consumidores existentes de asesores asalariados sin duplicar el sueldo.
-- El comisionista no se incorpora al flujo legado de asistencia.
CREATE FUNCTION sgi_asesores_privado.vincular_condiciones_rrhh() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
 BEGIN
 UPDATE sgi_asesores_privado.condiciones_laborales c SET id_asesor=NEW.id_asesor
 FROM public.rrhh_trabajadores t WHERE t.id_trabajador=c.id_trabajador AND t.id_persona=NEW.id_persona
 AND c.id_asesor IS NULL AND c.esquema='SUELDO_FIJO';
 UPDATE sgi_asesores_privado.jornadas j SET id_asesor=NEW.id_asesor
 FROM sgi_asesores_privado.condiciones_laborales c WHERE c.id_condicion=j.id_condicion AND c.id_asesor=NEW.id_asesor AND j.id_asesor IS NULL;
 RETURN NULL;
 END $$;
CREATE TRIGGER trg_asesor_vincular_rrhh AFTER INSERT OR UPDATE OF id_estado_asesor ON public.com_asesores
 FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.vincular_condiciones_rrhh();

-- La transacción de alta conserva identidad, contrato, condición y jornada juntos.
DO $patch$
DECLARE d text; a text:=$anchor$    p_resultado := JSONB_BUILD_OBJECT(
        'idTrabajador', v_id_trabajador,$anchor$;
BEGIN
 d:=replace(pg_get_functiondef('public.sp_rrhh_registrar_trabajador(bigint,jsonb)'::regprocedure),chr(13),'');
 IF strpos(d,a)=0 OR strpos(d,'alta_condicion_rrhh')>0 THEN RAISE EXCEPTION 'RRHH_ALTA_ANCLA_INVALIDA'; END IF;
 d:=replace(d,a,$ins$    PERFORM sgi_asesores_privado.alta_condicion_rrhh(p_id_actor,v_id_trabajador,p_datos->'condicionEconomica');

$ins$||a);
 EXECUTE d;
END $patch$;

-- El motor consulta la misma condición económica a la fecha de firma, incluso si
-- aún no hay enlace de asistencia al asesor. No modifica devengos existentes.
DO $patch$
DECLARE d text; a text:=$anchor$SELECT * INTO laboral FROM sgi_asesores_privado.condiciones_laborales WHERE id_asesor=fila.id_asesor AND desde<=referencia ORDER BY desde DESC LIMIT 1;$anchor$;
BEGIN
 d:=pg_get_functiondef('sgi_asesores_privado.previsualizar(bigint,boolean)'::regprocedure);
 IF strpos(d,a)=0 THEN RAISE EXCEPTION 'RRHH_MOTOR_ANCLA_INVALIDA'; END IF;
 d:=replace(d,a,$ins$SELECT c.* INTO laboral FROM sgi_asesores_privado.condiciones_laborales c
 JOIN public.rrhh_trabajadores w USING(id_trabajador) JOIN public.com_asesores a USING(id_persona)
 WHERE a.id_asesor=fila.id_asesor AND c.desde<=referencia
 AND w.fecha_ingreso<=referencia AND (w.fecha_cese IS NULL OR w.fecha_cese>=referencia)
 AND rrhh_contratos_privado.vigente(w.id_trabajador,referencia)
 ORDER BY c.desde DESC,c.id_condicion DESC LIMIT 1;$ins$);
 d:=replace(d,$a$IF laboral.esquema='SUELDO_FIJO' THEN$a$,$b$IF laboral.esquema IN ('SUELDO_FIJO','HONORARIOS_FIJOS') THEN$b$);
 EXECUTE d;
END $patch$;

-- Prorrateo de la nómina existente: solo días cubiertos por contrato. La
-- comisión ya ganada no se pierde por el vencimiento de un contrato.
DO $patch$
DECLARE d text; a text:=$a$AND (w.fecha_cese IS NULL OR w.fecha_cese>=f.d) ORDER BY$a$;
 b text:=$b$WHERE l.id_asesor=p_asesor AND l.id_trabajador=t.id_trabajador AND l.desde<=f.d$b$;
 c text:=$c$FROM laborales WHERE id_condicion IS NOT NULL GROUP BY$c$;
BEGIN
 d:=pg_get_functiondef('sgi_asesores_privado.preliquidar(bigint,date,bigint)'::regprocedure);
 IF strpos(d,a)=0 OR strpos(d,b)=0 OR strpos(d,c)=0 THEN RAISE EXCEPTION 'RRHH_LIQUIDACION_ANCLA_INVALIDA'; END IF;
 d:=replace(d,a,$x$AND (w.fecha_cese IS NULL OR w.fecha_cese>=f.d) AND rrhh_contratos_privado.vigente(w.id_trabajador,f.d) ORDER BY$x$);
 d:=replace(d,b,$x$WHERE l.id_trabajador=t.id_trabajador AND l.desde<=f.d$x$);
 d:=replace(d,c,$x$FROM laborales WHERE id_condicion IS NOT NULL AND sueldo_mensual>0 GROUP BY$x$);
 EXECUTE d;
END $patch$;

REVOKE ALL ON FUNCTION sgi_asesores_privado.alta_condicion_rrhh(bigint,bigint,jsonb),sgi_asesores_privado.identidad_jornada_rrhh(),sgi_asesores_privado.vincular_condiciones_rrhh(),rrhh_contratos_privado.dias_cubiertos(bigint,date,date) FROM PUBLIC,anon,authenticated;
COMMIT;
