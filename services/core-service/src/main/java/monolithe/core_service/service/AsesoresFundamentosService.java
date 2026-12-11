package monolithe.core_service.service;

import java.math.BigDecimal;
import java.time.LocalDate;
import lombok.RequiredArgsConstructor;
import org.springframework.dao.DataAccessException;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

@Service
@RequiredArgsConstructor
public class AsesoresFundamentosService {
    private final JdbcTemplate jdbc;
    private final JsonMapper jsonMapper;
    @Transactional(readOnly=true)
    public JsonNode listar(long actor) {
        return consultar("SELECT public.sp_asesores_fundamentos_listar_v2(CAST(? AS bigint))::text",actor);
    }
    @Transactional
    public JsonNode politica(long actor,LocalDate desde,BigDecimal contado,BigDecimal financiada,String motivo) {
        return consultar("SELECT public.sp_asesores_politica_version_v1(CAST(? AS bigint),CAST(? AS date),CAST(? AS numeric),CAST(? AS numeric),CAST(? AS text))::text",actor,desde,contado,financiada,motivo);
    }
    @Transactional
    public JsonNode reclasificarExterno(long actor,long trabajador,long asesor,LocalDate desde,BigDecimal contado,BigDecimal financiada,boolean confirmado,String motivo){return consultar("SELECT public.sp_rrhh_reclasificar_externo_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS numeric),CAST(? AS numeric),CAST(? AS boolean),CAST(? AS text))::text",actor,trabajador,asesor,desde,contado,financiada,confirmado,motivo);}
    @Transactional
    public JsonNode transicionTrabajador(long actor,long trabajador,long esperada,LocalDate desde,Long horario,int vinculo,String motivo,JsonNode condicion){return consultar("SELECT public.sp_rrhh_transicion_laboral_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS bigint),CAST(? AS integer),CAST(? AS text),CAST(? AS jsonb))::text",actor,trabajador,esperada,desde,horario,vinculo,motivo,condicion.toString());}
    @Transactional(readOnly=true)
    public JsonNode remuneracionesTrabajadores(long actor){
        return consultar("SELECT public.sp_rrhh_remuneraciones_listar_v1(CAST(? AS bigint))::text",actor);
    }
    @Transactional
    public JsonNode versionRemuneracion(long actor,long trabajador,Long esperada,LocalDate desde,Long horario,String motivo,JsonNode condicion){
        return consultar("SELECT public.sp_rrhh_remuneracion_version_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS bigint),CAST(? AS text),CAST(? AS jsonb))::text",actor,trabajador,esperada,desde,horario,motivo,condicion.toString());
    }
    @Transactional
    public JsonNode laboral(long actor,Long id,LocalDate desde,BigDecimal sueldo,Integer moneda,Long horario,String esquema,BigDecimal contado,BigDecimal financiada,String motivo) {
        return consultar("SELECT public.sp_asesores_laboral_version_v2(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS numeric),CAST(? AS integer),CAST(? AS bigint),CAST(? AS text),CAST(? AS numeric),CAST(? AS numeric),CAST(? AS text))::text",actor,id,desde,sueldo,moneda,horario,esquema,contado,financiada,motivo);
    }
    @Transactional
    public JsonNode altaExterna(long actor,Long persona,String nombre,String motivo) {
        return consultar("SELECT public.sp_asesores_externo_alta_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS text))::text",actor,persona,nombre,motivo);
    }
    @Transactional
    public JsonNode personalizada(long actor,Long id,LocalDate desde,boolean general,BigDecimal contado,BigDecimal financiada,String motivo) {
        return consultar("SELECT public.sp_asesores_tasa_personalizada_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS boolean),CAST(? AS numeric),CAST(? AS numeric),CAST(? AS text))::text",actor,id,desde,general,contado,financiada,motivo);
    }
    public JsonNode externo(long actor,Long id,LocalDate desde,BigDecimal contado,BigDecimal financiada,String motivo) {
        return consultar("SELECT public.sp_asesores_externo_version_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS numeric),CAST(? AS numeric),CAST(? AS text))::text",actor,id,desde,contado,financiada,motivo);
    }
    @Transactional(readOnly=true)
    public JsonNode motor(long actor){return consultar("SELECT public.sp_asesores_revision_motor_v1(CAST(? AS bigint))::text",actor);}
    @Transactional
    public JsonNode configurarMotor(long actor,boolean habilitar,String motivo){return consultar("SELECT public.sp_asesores_motor_configurar_v1(CAST(? AS bigint),CAST(? AS boolean),CAST(? AS text))::text",actor,habilitar,motivo);}
    @Transactional
    public JsonNode regularizar(long actor,long venta,String motivo,boolean sinPagoPrevio,String huella){return consultar("SELECT public.sp_asesores_regularizar_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS boolean),CAST(? AS text))::text",actor,venta,motivo,sinPagoPrevio,huella);}
    @Transactional(readOnly=true)
    public JsonNode recuperaciones(long actor){return consultar("SELECT public.sp_asesores_recuperaciones_listar_v1(CAST(? AS bigint))::text",actor);}
    @Transactional(readOnly=true)
    public JsonNode historialAnulacion(long actor,long comision){return consultar("SELECT public.sp_asesores_anulacion_historial_v1(CAST(? AS bigint),CAST(? AS bigint))::text",actor,comision);}
    @Transactional
    public JsonNode decidirRecuperacion(long actor,long recuperacion,String decision,BigDecimal monto,String motivo){
        return consultar("SELECT public.sp_asesores_recuperacion_decidir_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS numeric),CAST(? AS text))::text",actor,recuperacion,decision,monto,motivo);
    }
    @Transactional(readOnly=true)
    public JsonNode resumen(long actor){return consultar("SELECT public.sp_asesores_resumen_v1(CAST(? AS bigint))::text",actor);}
    @Transactional(readOnly=true)
    public JsonNode asistencia(long actor,LocalDate desde,LocalDate hasta){return consultar("SELECT public.sp_asesores_asistencia_listar_v1(CAST(? AS bigint),CAST(? AS date),CAST(? AS date))::text",actor,desde,hasta);}
    @Transactional
    public JsonNode jornada(long actor,long asesor,LocalDate desde,java.util.List<Integer> minutos,java.util.List<Integer> entradas,java.util.List<Integer> salidas,java.util.List<Integer> pausas,int divisor,String motivo){
        return consultar("SELECT public.sp_asesores_jornada_v2(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS integer[]),CAST(? AS integer[]),CAST(? AS integer[]),CAST(? AS integer[]),CAST(? AS integer),CAST(? AS text))::text",actor,asesor,desde,arregloJornada(minutos),arregloJornada(entradas),arregloJornada(salidas),arregloJornada(pausas),divisor,motivo);
    }
    @Transactional
    public JsonNode jornadaGlobal(long actor,java.util.List<Long> asesores,LocalDate desde,java.util.List<Integer> minutos,java.util.List<Integer> entradas,java.util.List<Integer> salidas,java.util.List<Integer> pausas,int divisor,String motivo){
        String ids="{"+asesores.stream().map(String::valueOf).collect(java.util.stream.Collectors.joining(","))+"}";
        return consultar("SELECT public.sp_asesores_jornada_global_v1(CAST(? AS bigint),CAST(? AS bigint[]),CAST(? AS date),CAST(? AS integer[]),CAST(? AS integer[]),CAST(? AS integer[]),CAST(? AS integer[]),CAST(? AS integer),CAST(? AS text))::text",actor,ids,desde,arregloJornada(minutos),arregloJornada(entradas),arregloJornada(salidas),arregloJornada(pausas),divisor,motivo);
    }
    @Transactional(readOnly=true)
    public JsonNode asistenciaTrabajadores(long actor,LocalDate desde,LocalDate hasta){return consultar("SELECT public.sp_rrhh_asistencia_listar_v1(CAST(? AS bigint),CAST(? AS date),CAST(? AS date))::text",actor,desde,hasta);}
    @Transactional
    public JsonNode jornadaTrabajador(long actor,long asesor,LocalDate desde,java.util.List<Integer> minutos,java.util.List<Integer> entradas,java.util.List<Integer> salidas,java.util.List<Integer> pausas,int divisor,String motivo){
        return consultar("SELECT public.sp_rrhh_jornada_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS integer[]),CAST(? AS integer[]),CAST(? AS integer[]),CAST(? AS integer[]),CAST(? AS integer),CAST(? AS text))::text",actor,asesor,desde,arregloJornada(minutos),arregloJornada(entradas),arregloJornada(salidas),arregloJornada(pausas),divisor,motivo);
    }
    @Transactional
    public JsonNode jornadaTrabajadores(long actor,java.util.List<Long> asesores,LocalDate desde,java.util.List<Integer> minutos,java.util.List<Integer> entradas,java.util.List<Integer> salidas,java.util.List<Integer> pausas,int divisor,String motivo){
        String ids="{"+asesores.stream().map(String::valueOf).collect(java.util.stream.Collectors.joining(","))+"}";
        return consultar("SELECT public.sp_rrhh_jornada_global_v1(CAST(? AS bigint),CAST(? AS bigint[]),CAST(? AS date),CAST(? AS integer[]),CAST(? AS integer[]),CAST(? AS integer[]),CAST(? AS integer[]),CAST(? AS integer),CAST(? AS text))::text",actor,ids,desde,arregloJornada(minutos),arregloJornada(entradas),arregloJornada(salidas),arregloJornada(pausas),divisor,motivo);
    }
    @Transactional
    public JsonNode validarTrabajador(long actor,long trabajador,LocalDate fecha,String estado,String motivo){return consultar("SELECT public.sp_rrhh_validar_marcaciones_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS text),CAST(? AS text))::text",actor,trabajador,fecha,estado,motivo);}
    private static String arregloJornada(java.util.List<Integer> valores){return "{"+valores.stream().map(String::valueOf).collect(java.util.stream.Collectors.joining(","))+"}";}
    @Transactional
    public JsonNode registrarAsistencia(long actor,long asesor,LocalDate fecha,String estado,String motivo){
        return consultar("SELECT public.sp_asesores_asistencia_registrar_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS text),CAST(? AS text))::text",actor,asesor,fecha,estado,motivo);
    }
    @Transactional
    public JsonNode decidirAsistencia(long actor,long id,int version,String estado,String motivo){
        return consultar("SELECT public.sp_asesores_asistencia_decidir_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS integer),CAST(? AS text),CAST(? AS text))::text",actor,id,version,estado,motivo);
    }
    @Transactional(readOnly=true)
    public JsonNode liquidacionesTrabajadores(long actor,LocalDate periodo){return consultar("SELECT public.sp_rrhh_liquidaciones_listar_v1(CAST(? AS bigint),CAST(? AS date))::text",actor,periodo);}
    @Transactional(readOnly=true)
    public JsonNode preliquidarTrabajador(long actor,long trabajador,LocalDate periodo){return consultar("SELECT public.sp_rrhh_preliquidar_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date))::text",actor,trabajador,periodo);}
    @Transactional
    public JsonNode bonoTrabajador(long actor,long trabajador,LocalDate periodo,String tipo,String nombre,int moneda,BigDecimal monto,String motivo){return consultar("SELECT public.sp_rrhh_bono_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS text),CAST(? AS text),CAST(? AS integer),CAST(? AS numeric),CAST(? AS text))::text",actor,trabajador,periodo,tipo,nombre,moneda,monto,motivo);}
    @Transactional
    public JsonNode anularBonoTrabajador(long actor,long id,String motivo){return consultar("SELECT public.sp_rrhh_bono_anular_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text))::text",actor,id,motivo);}
    @Transactional
    public JsonNode revisarLiquidacionTrabajador(long actor,long trabajador,LocalDate periodo,String huella,String motivo){return consultar("SELECT public.sp_rrhh_liquidacion_revisar_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS text),CAST(? AS text))::text",actor,trabajador,periodo,huella,motivo);}
    @Transactional
    public JsonNode decidirLiquidacionTrabajador(long actor,long id,String accion,String huella,String motivo){return consultar("SELECT public.sp_rrhh_liquidacion_decidir_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS text),CAST(? AS text))::text",actor,id,accion,huella,motivo);}
    @Transactional(readOnly=true)
    public JsonNode liquidaciones(long actor,LocalDate periodo){return consultar("SELECT public.sp_asesores_liquidaciones_listar_v1(CAST(? AS bigint),CAST(? AS date))::text",actor,periodo);}
    @Transactional(readOnly=true)
    public JsonNode preliquidar(long actor,long asesor,LocalDate periodo){return consultar("SELECT public.sp_asesores_preliquidar_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date))::text",actor,asesor,periodo);}
    @Transactional
    public JsonNode bono(long actor,long asesor,LocalDate periodo,String tipo,String nombre,int moneda,BigDecimal monto,BigDecimal meta,String motivo){
        return consultar("SELECT public.sp_asesores_bono_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS text),CAST(? AS text),CAST(? AS integer),CAST(? AS numeric),CAST(? AS numeric),CAST(? AS text))::text",actor,asesor,periodo,tipo,nombre,moneda,monto,meta,motivo);
    }
    @Transactional
    public JsonNode anularBono(long actor,long id,String motivo){return consultar("SELECT public.sp_asesores_bono_anular_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text))::text",actor,id,motivo);}
    @Transactional
    public JsonNode revisarLiquidacion(long actor,long asesor,LocalDate periodo,String huella,String motivo){
        return consultar("SELECT public.sp_asesores_liquidacion_revisar_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS text),CAST(? AS text))::text",actor,asesor,periodo,huella,motivo);
    }
    @Transactional
    public JsonNode decidirLiquidacion(long actor,long id,String accion,String huella,String motivo){
        return consultar("SELECT public.sp_asesores_liquidacion_decidir_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS text),CAST(? AS text))::text",actor,id,accion,huella,motivo);
    }
    @Transactional(readOnly=true)
    public JsonNode finanzas(long actor){return consultar("SELECT public.sp_asesores_fin_listar_v1(CAST(? AS bigint))::text",actor);}
    @Transactional
    public JsonNode cuentaEgreso(long actor,long id,boolean habilitar,String motivo){return consultar("SELECT public.sp_asesores_fin_cuenta_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS boolean),CAST(? AS text))::text",actor,id,habilitar,motivo);}
    @Transactional
    public JsonNode evidenciaFin(long actor,String tipo,long origen,String nombre,String mime,String base64){return consultar("SELECT public.sp_asesores_fin_evidencia_v1(CAST(? AS bigint),CAST(? AS text),CAST(? AS bigint),CAST(? AS text),CAST(? AS text),CAST(? AS text))::text",actor,tipo,origen,nombre,mime,base64);}
    @Transactional(readOnly=true)
    public JsonNode leerEvidenciaFin(long actor,long id){return consultar("SELECT public.sp_asesores_fin_evidencia_leer_v1(CAST(? AS bigint),CAST(? AS bigint))::text",actor,id);}
    @Transactional
    public JsonNode registrarFin(long actor,String tipo,long origen,long cuenta,LocalDate fecha,String referencia,BigDecimal monto,java.util.UUID evidencia,String huella,String motivo){
        return consultar("SELECT public.sp_asesores_fin_registrar_v1(CAST(? AS bigint),CAST(? AS text),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS text),CAST(? AS numeric),CAST(? AS uuid),CAST(? AS text),CAST(? AS text))::text",actor,tipo,origen,cuenta,fecha,referencia,monto,evidencia,huella,motivo);
    }
    @Transactional
    public JsonNode decidirFin(long actor,long id,String accion,String motivo){return consultar("SELECT public.sp_asesores_fin_decidir_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS text))::text",actor,id,accion,motivo);}
    @Transactional(readOnly=true)
    public JsonNode reportes(long actor,LocalDate desde,LocalDate hasta,Long asesor){return consultar("SELECT public.sp_asesores_reportes_v1(CAST(? AS bigint),CAST(? AS date),CAST(? AS date),CAST(? AS bigint))::text",actor,desde,hasta,asesor);}
    @Transactional(readOnly=true)
    public JsonNode avisos(long actor){return consultar("SELECT public.sp_asesores_avisos_v1(CAST(? AS bigint))::text",actor);}
    @Transactional(readOnly=true)
    public JsonNode miAsistencia(long actor){return consultar("SELECT public.sp_asesores_mi_asistencia_v1(CAST(? AS bigint))::text",actor);}
    @Transactional(readOnly=true)
    public JsonNode controlMarcaciones(long actor,LocalDate fecha){return consultar("SELECT public.sp_asesores_control_marcaciones_v1(CAST(? AS bigint),CAST(? AS date))::text",actor,fecha);}
    @Transactional
    public JsonNode sede(long actor,Long id,String nombre,BigDecimal lat,BigDecimal lon,int radio,int precision,boolean activa,String motivo){return consultar("SELECT public.sp_asesores_sede_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS numeric),CAST(? AS numeric),CAST(? AS integer),CAST(? AS integer),CAST(? AS boolean),CAST(? AS text))::text",actor,id,nombre,lat,lon,radio,precision,activa,motivo);}
    @Transactional(readOnly=true)
    public JsonNode terminales(long actor){return consultar("SELECT public.sp_asesores_terminales_listar_v1(CAST(? AS bigint))::text",actor);}
    @Transactional
    public JsonNode terminalAlta(long actor,long sede,String nombre,String huella,String motivo){return consultar("SELECT public.sp_asesores_terminal_alta_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS text),CAST(? AS text))::text",actor,sede,nombre,huella,motivo);}
    @Transactional
    public JsonNode terminalRevocar(long actor,long terminal,String motivo){return consultar("SELECT public.sp_asesores_terminal_revocar_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text))::text",actor,terminal,motivo);}
    @Transactional(readOnly=true)
    public JsonNode sedesTrabajadores(long actor){return consultar("SELECT public.sp_rrhh_sedes_listar_v1(CAST(? AS bigint))::text",actor);}
    @Transactional
    public JsonNode sedesTrabajadorAsignar(long actor,long trabajador,Long version,String modo,java.util.List<Long> sedes,String motivo){
        String ids="{"+sedes.stream().map(String::valueOf).collect(java.util.stream.Collectors.joining(","))+"}";
        return consultar("SELECT public.sp_rrhh_sedes_asignar_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS bigint[]),CAST(? AS text))::text",actor,trabajador,version,modo,ids,motivo);
    }
    @Transactional
    public JsonNode sedesAsignar(long actor,long asesor,String modo,java.util.List<Long> sedes,String motivo){
        String ids="{"+sedes.stream().map(String::valueOf).collect(java.util.stream.Collectors.joining(","))+"}";
        return consultar("SELECT public.sp_asesores_sedes_asignar_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS bigint[]),CAST(? AS text))::text",actor,asesor,modo,ids,motivo);
    }
    @Transactional
    public JsonNode qrTerminal(long actor,long terminal,String credencial){return consultar("SELECT public.sp_asesores_qr_terminal_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text))::text",actor,terminal,credencial);}
    @Transactional
    public JsonNode qr(long actor,long sede,BigDecimal lat,BigDecimal lon,BigDecimal precision){return consultar("SELECT public.sp_asesores_qr_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS numeric),CAST(? AS numeric),CAST(? AS numeric))::text",actor,sede,lat,lon,precision);}
    @Transactional
    public JsonNode marcar(long actor,String codigo,String tipo,BigDecimal lat,BigDecimal lon,BigDecimal precision){return consultar("SELECT public.sp_asesores_marcar_v1(CAST(? AS bigint),CAST(? AS text),CAST(? AS text),CAST(? AS numeric),CAST(? AS numeric),CAST(? AS numeric))::text",actor,codigo,tipo,lat,lon,precision);}
    @Transactional
    public JsonNode validarMarcaciones(long actor,long asesor,LocalDate fecha,String estado,String motivo){return consultar("SELECT public.sp_asesores_validar_marcaciones_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS text),CAST(? AS text))::text",actor,asesor,fecha,estado,motivo);}
    // Mensajes públicos acotados al módulo: nunca devolver el SQL ni detalles internos.
    static String errorAsistencia(String sql,String mensaje){
        String operacion;
        if(sql.contains("sp_asesores_terminales_listar_v1")) operacion="consultar los terminales autorizados";
        else if(sql.contains("sp_asesores_terminal_alta_v1")) operacion="autorizar el terminal";
        else if(sql.contains("sp_asesores_terminal_revocar_v1")) operacion="revocar el terminal";
        else if(sql.contains("sp_asesores_sedes_asignar_v1")) operacion="asignar las sedes al asesor";
        else if(sql.contains("sp_asesores_qr_terminal_v1")||sql.contains("sp_asesores_qr_v1")) operacion="emitir el QR de asistencia";
        else if(sql.contains("sp_asesores_sede_v1")) operacion="guardar la sede";
        else if(sql.contains("sp_asesores_marcar_v1")) operacion="registrar la marcación";
        else if(sql.contains("sp_asesores_mi_asistencia_v1")) operacion="consultar tu jornada";
        else if(sql.contains("sp_asesores_control_marcaciones_v1")) operacion="consultar las sedes y marcaciones";
        else if(sql.contains("sp_asesores_validar_marcaciones_v1")) operacion="validar la asistencia";
        else return null;
        if(mensaje!=null){
            // Solo mensajes de negocio conocidos, sin copiar el texto de la excepción.
            for(String permitido:java.util.List.of(
              "Sede no habilitada.","Terminal no autorizado o revocado.","Terminal revocado o no autorizado.","Credencial inválida.","Espere antes de renovar el QR.","Sede no autorizada para el asesor.","QR vencido o no autorizado.","Sede modificada o deshabilitada.","GPS no disponible o precisión insuficiente.","Ubicación fuera de sede o margen de precisión insuficiente.","Sin jornada vigente programada.","Marcación ya registrada.","Salida requiere entrada y un QR nuevo.","Vínculo laboral no habilitado.","Periodo cerrado.","Seleccione sedes activas.","Terminal inexistente o revocado.","Actualice el sistema y autorice un terminal.")){
                if(mensaje.contains("ASESOR_DENEGADO|"+permitido)||mensaje.contains("ASESOR_CONFLICTO|"+permitido)||mensaje.contains("ASESOR_INVALIDO|"+permitido))return permitido;
            }
            if(mensaje.contains("ASESOR_DENEGADO|"))return "No tienes autorización para "+operacion+".";
            if(mensaje.contains("ASESOR_CONFLICTO|"))return "No se pudo "+operacion+": actualiza los datos y revisa el estado de la sede o terminal.";
            if(mensaje.contains("ASESOR_INVALIDO|"))return "Revisa los datos requeridos para "+operacion+".";
        }
        return "No fue posible "+operacion+". Intenta actualizar; si persiste, contacta al administrador.";
    }
    private JsonNode consultar(String sql,Object... args) {
        try {
            String resultado=jdbc.queryForObject(sql,String.class,args);
            if(resultado==null)throw new IllegalStateException("Respuesta nula");
            return jsonMapper.readTree(resultado);
        } catch(DataAccessException ex) {
            String mensaje=ex.getMostSpecificCause().getMessage();
            String asistencia=errorAsistencia(sql,mensaje);
            if(asistencia!=null){
                HttpStatus estado=mensaje!=null&&mensaje.contains("ASESOR_DENEGADO|")?HttpStatus.FORBIDDEN:mensaje!=null&&mensaje.contains("ASESOR_CONFLICTO|")?HttpStatus.CONFLICT:mensaje!=null&&mensaje.contains("ASESOR_INVALIDO|")?HttpStatus.BAD_REQUEST:HttpStatus.SERVICE_UNAVAILABLE;
                throw new ResponseStatusException(estado,asistencia,ex);
            }
            if(mensaje!=null&&mensaje.contains("ASESOR_DENEGADO|"))throw new ResponseStatusException(HttpStatus.FORBIDDEN,"No tiene autorización para esta operación.",ex);
            if(mensaje!=null&&mensaje.contains("ASESOR_CONFLICTO|"))throw new ResponseStatusException(HttpStatus.CONFLICT,"El estado o las condiciones de la operación cambiaron. Actualice la información y revise el expediente.",ex);
            if(sql.contains("sp_asesores_fin_cuenta_v1")&&mensaje!=null&&mensaje.contains("ASESOR_INVALIDO|"))throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"No se pudo cambiar la autorización de egresos. Verifica que la cuenta esté activa, vigente y que el sustento cumpla la longitud requerida.",ex);
            if(mensaje!=null&&mensaje.contains("ASESOR_INVALIDO|"))throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Revise la identidad, condiciones, fecha y motivo.",ex);
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No fue posible consultar o guardar las condiciones económicas.",ex);
        }
    }
}
