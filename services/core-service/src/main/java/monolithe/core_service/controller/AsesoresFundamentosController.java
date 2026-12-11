package monolithe.core_service.controller;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.*;
import monolithe.core_service.service.CommercialMfaClient;
import tools.jackson.databind.json.JsonMapper;
import org.springframework.web.bind.annotation.RequestHeader;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import lombok.RequiredArgsConstructor;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;
import monolithe.core_service.service.AsesoresFundamentosService;
import tools.jackson.databind.JsonNode;

/** Las condiciones económicas no se exponen al portal cliente ni por RPC del navegador. */
@RestController
@RequestMapping("/api/core/crm/asesores-fundamentos")
@RequiredArgsConstructor
public class AsesoresFundamentosController {
    private final AsesoresFundamentosService servicio;
    private final CommercialMfaClient mfa;
    private final JsonMapper mapper;
    public record Tasas(Long idAsesor,@NotNull LocalDate desde,
        @NotNull @DecimalMin("0") @DecimalMax("100") @Digits(integer=3,fraction=4) BigDecimal tasaContado,
        @NotNull @DecimalMin("0") @DecimalMax("100") @Digits(integer=3,fraction=4) BigDecimal tasaFinanciada,
        @NotBlank @Size(min=5,max=500) String motivo) {}
    public record TasasPersonalizadas(@NotNull @Positive Long idAsesor,@NotNull LocalDate desde,@NotNull Boolean usarGeneral,
        @DecimalMin("0") @DecimalMax("100") @Digits(integer=3,fraction=4) BigDecimal tasaContado,
        @DecimalMin("0") @DecimalMax("100") @Digits(integer=3,fraction=4) BigDecimal tasaFinanciada,
        @NotBlank @Size(min=5,max=500) String motivo) {}
    public record Laboral(@NotNull @Positive Long idAsesor,@NotNull LocalDate desde,
        @NotNull @DecimalMin("0.01") @Digits(integer=12,fraction=2) BigDecimal sueldo,
        @NotNull @Positive Integer idMoneda,@NotNull @Positive Long idHorario,
        @NotBlank @Pattern(regexp="INTERNO") String tipo,
        @NotBlank @Pattern(regexp="GENERAL|PERSONALIZADA|SUELDO_FIJO") String esquema,
        @DecimalMin("0") @DecimalMax("100") @Digits(integer=3,fraction=4) BigDecimal tasaContado,
        @DecimalMin("0") @DecimalMax("100") @Digits(integer=3,fraction=4) BigDecimal tasaFinanciada,
        @NotBlank @Size(min=5,max=500) String motivo) {}
    public record ReclasificarExterno(@NotNull @Positive Long idTrabajador,@NotNull @Positive Long idAsesor,@NotNull LocalDate desde,@NotNull @DecimalMin("0") @DecimalMax("100") @Digits(integer=3,fraction=4) BigDecimal tasaContado,@NotNull @DecimalMin("0") @DecimalMax("100") @Digits(integer=3,fraction=4) BigDecimal tasaFinanciada,@NotNull @AssertTrue Boolean contratoConfirmado,@NotBlank @Size(min=20,max=500) String motivo){}
    public record TransicionTrabajador(@NotNull @Positive Long idTrabajador,@NotNull @Positive Long idCondicionEsperada,@NotNull LocalDate desde,@Positive Long idHorario,@NotNull @Positive Integer idTipoVinculoLaboral,@NotBlank @Size(min=20,max=500) String motivo,@NotNull JsonNode condicionEconomica){}
    public record RemuneracionTrabajador(@NotNull @Positive Long idTrabajador,@Positive Long idCondicionEsperada,
        @NotNull LocalDate desde,@Positive Long idHorario,@NotBlank @Size(min=10,max=500) String motivo,
        @NotNull JsonNode condicionEconomica) {}
    public record AltaExterna(@NotNull @Positive Long idPersona,
        @NotBlank @Size(max=300) String nombre,@NotBlank @Size(min=5,max=500) String motivo) {}

    public record Inicio(@NotBlank String accion,@NotNull JsonNode datos){}
    public record Codigo(@NotNull UUID challengeId,@NotBlank @Pattern(regexp="[0-9]{6}") String codigo){}
    public record Comision(@NotNull @Positive Long idComision){}
    public record Regularizar(@NotNull @Positive Long idVenta,@NotBlank @Size(min=20,max=500) String motivo,@NotNull Boolean sinPagoPrevio,@NotBlank @Pattern(regexp="[a-f0-9]{64}") String huella){}
    public record DecisionRecuperacion(@NotNull @Positive Long idRecuperacion,
        @NotBlank @Pattern(regexp="NO_RECUPERAR|PARCIAL|TOTAL") String decision,
        @NotNull @DecimalMin("0") @Digits(integer=12,fraction=2) BigDecimal monto,
        @NotBlank @Size(min=20,max=500) String motivo){}
    public record Jornada(@NotNull @Positive Long idAsesor,@NotNull LocalDate desde,
        @NotNull @Size(min=7,max=7) List<@NotNull @Min(0) @Max(720) Integer> minutos,
        @NotNull @Size(min=7,max=7) List<@NotNull @Min(-1) @Max(1439) Integer> entradas,
        @NotNull @Size(min=7,max=7) List<@NotNull @Min(-1) @Max(1439) Integer> salidas,
        @NotNull @Size(min=7,max=7) List<@NotNull @Min(0) @Max(719) Integer> pausas,
        @NotNull @Min(1) @Max(31) Integer divisor,
        @NotBlank @Size(min=10,max=500) String motivo){}
    public record JornadaGlobal(@NotNull @Size(min=1,max=500) List<@NotNull @Positive Long> idsAsesores,@NotNull LocalDate desde,
        @NotNull @Size(min=7,max=7) List<@NotNull @Min(0) @Max(720) Integer> minutos,
        @NotNull @Size(min=7,max=7) List<@NotNull @Min(-1) @Max(1439) Integer> entradas,
        @NotNull @Size(min=7,max=7) List<@NotNull @Min(-1) @Max(1439) Integer> salidas,
        @NotNull @Size(min=7,max=7) List<@NotNull @Min(0) @Max(719) Integer> pausas,
        @NotNull @Min(1) @Max(31) Integer divisor,
        @NotBlank @Size(min=10,max=500) String motivo){}
    public record JornadaTrabajador(@NotNull @Positive Long idTrabajador,@NotNull LocalDate desde,
        @NotNull @Size(min=7,max=7) List<@NotNull @Min(0) @Max(720) Integer> minutos,
        @NotNull @Size(min=7,max=7) List<@NotNull @Min(-1) @Max(1439) Integer> entradas,
        @NotNull @Size(min=7,max=7) List<@NotNull @Min(-1) @Max(1439) Integer> salidas,
        @NotNull @Size(min=7,max=7) List<@NotNull @Min(0) @Max(719) Integer> pausas,
        @NotNull @Min(1) @Max(31) Integer divisor,
        @NotBlank @Size(min=10,max=500) String motivo){}
    public record JornadaTrabajadores(@NotNull @Size(min=1,max=500) List<@NotNull @Positive Long> idsTrabajadores,@NotNull LocalDate desde,
        @NotNull @Size(min=7,max=7) List<@NotNull @Min(0) @Max(720) Integer> minutos,
        @NotNull @Size(min=7,max=7) List<@NotNull @Min(-1) @Max(1439) Integer> entradas,
        @NotNull @Size(min=7,max=7) List<@NotNull @Min(-1) @Max(1439) Integer> salidas,
        @NotNull @Size(min=7,max=7) List<@NotNull @Min(0) @Max(719) Integer> pausas,
        @NotNull @Min(1) @Max(31) Integer divisor,
        @NotBlank @Size(min=10,max=500) String motivo){}
    public record Asistencia(@NotNull @Positive Long idAsesor,@NotNull LocalDate fecha,
        @NotBlank @Pattern(regexp="PRESENTE|FALTA_PENDIENTE|EXCLUIDA") String estado,
        @NotBlank @Size(min=5,max=500) String motivo){}
    public record AsistenciaTrabajador(@NotNull @Positive Long idTrabajador,@NotNull LocalDate fecha,@NotBlank @Pattern(regexp="PRESENTE") String estado,@NotBlank @Size(min=10,max=350) String motivo){}
    public record DecisionAsistencia(@NotNull @Positive Long idAsistencia,@NotNull @Positive Integer version,
        @NotBlank @Pattern(regexp="PRESENTE|FALTA_PENDIENTE|JUSTIFICADA|INJUSTIFICADA|EXCLUIDA") String estado,
        @NotBlank @Size(min=10,max=500) String motivo){}
    public record Bono(@NotNull @Positive Long idAsesor,@NotNull LocalDate periodo,
        @NotBlank @Pattern(regexp="FIJO|EXTRAORDINARIO|META_VENTAS|META_IMPORTE") String tipo,
        @NotBlank @Size(min=3,max=120) String nombre,@NotNull @Positive Integer idMoneda,
        @NotNull @DecimalMin("0.01") @Digits(integer=12,fraction=2) BigDecimal monto,
        @DecimalMin("0.01") @Digits(integer=12,fraction=2) BigDecimal meta,
        @NotBlank @Size(min=10,max=500) String motivo){}
    public record BonoTrabajador(@NotNull @Positive Long idTrabajador,@NotNull LocalDate periodo,
        @NotBlank @Pattern(regexp="FIJO|EXTRAORDINARIO") String tipo,
        @NotBlank @Size(min=3,max=120) String nombre,@NotNull @Positive Integer idMoneda,
        @NotNull @DecimalMin("0.01") @Digits(integer=12,fraction=2) BigDecimal monto,
        @NotBlank @Size(min=10,max=500) String motivo) {}
    public record RevisarLiquidacionTrabajador(@NotNull @Positive Long idTrabajador,@NotNull LocalDate periodo,
        @NotBlank @Pattern(regexp="[a-f0-9]{64}") String huella,@NotBlank @Size(min=20,max=500) String motivo) {}
    public record AnularBono(@NotNull @Positive Long idBono,@NotBlank @Size(min=20,max=500) String motivo){}
    public record RevisarLiquidacion(@NotNull @Positive Long idAsesor,@NotNull LocalDate periodo,
        @NotBlank @Pattern(regexp="[a-f0-9]{64}") String huella,@NotBlank @Size(min=20,max=500) String motivo){}
    public record DecisionLiquidacion(@NotNull @Positive Long idLiquidacion,
        @NotBlank @Pattern(regexp="APROBAR|ANULAR") String accion,
        @NotBlank @Pattern(regexp="[a-f0-9]{64}") String huella,@NotBlank @Size(min=20,max=500) String motivo){}
    public record CuentaEgreso(@NotNull @Positive Long idCuenta,@NotNull Boolean habilitar,@NotBlank @Size(min=10,max=500) String motivo){}
    public record EvidenciaFin(@NotBlank @Pattern(regexp="LIQUIDACION|RECUPERACION") String tipo,@NotNull @Positive Long origen,
        @NotBlank @Size(max=180) String nombre,@NotBlank @Pattern(regexp="application/pdf|image/jpeg|image/png") String mime,
        @NotBlank @Size(max=1398104) String base64){}
    public record RegistroFin(@NotBlank @Pattern(regexp="LIQUIDACION|RECUPERACION") String tipo,@NotNull @Positive Long origen,
        @NotNull @Positive Long idCuenta,@NotNull LocalDate fecha,@NotBlank @Size(min=3,max=100) String referencia,
        @NotNull @DecimalMin("0.01") @Digits(integer=12,fraction=2) BigDecimal monto,@NotNull UUID idEvidencia,
        @NotBlank @Pattern(regexp="[a-f0-9]{64}") String huella,@NotBlank @Size(min=20,max=500) String motivo){}
    public record DecisionFin(@NotNull @Positive Long id,@NotBlank @Pattern(regexp="CONFIRMAR|RECHAZAR") String accion,@NotBlank @Size(min=20,max=500) String motivo){}
    public record SedeAsistencia(@Positive Long id,@NotBlank @Size(min=3,max=120) String nombre,@NotNull @DecimalMin("-90") @DecimalMax("90") BigDecimal lat,@NotNull @DecimalMin("-180") @DecimalMax("180") BigDecimal lon,@NotNull @Min(30) @Max(200) Integer radio,@NotNull @Min(10) @Max(80) Integer precision,@NotNull Boolean activa,@NotBlank @Size(min=10,max=500) String motivo){}
    public record TerminalAlta(@NotBlank @Pattern(regexp="TERMINAL_ALTA") String operacion,@NotNull @Positive Long idSede,@NotBlank @Size(min=3,max=120) String nombre,@NotBlank @Pattern(regexp="[a-f0-9]{64}") String huella,@NotBlank @Size(min=10,max=500) String motivo){}
    public record TerminalRevocar(@NotBlank @Pattern(regexp="TERMINAL_REVOCAR") String operacion,@NotNull @Positive Long idTerminal,@NotBlank @Size(min=10,max=500) String motivo){}
    public record SedesTrabajador(@NotBlank @Pattern(regexp="SEDES_ASIGNAR") String operacion,@NotNull @Positive Long idTrabajador,@Positive Long versionEsperada,@NotBlank @Pattern(regexp="TODAS|FIJA|MULTIPLE") String modo,@NotNull @Size(max=500) List<@NotNull @Positive Long> sedes,@NotBlank @Size(min=10,max=500) String motivo){}
    public record SedesAsignar(@NotBlank @Pattern(regexp="SEDES_ASIGNAR") String operacion,@NotNull @Positive Long idAsesor,@NotBlank @Pattern(regexp="TODAS|FIJA|MULTIPLE") String modo,@NotNull @Size(max=500) List<@NotNull @Positive Long> sedes,@NotBlank @Size(min=10,max=500) String motivo){}
    public record QrTerminal(@NotNull @Positive Long idTerminal,@NotBlank @Pattern(regexp="[a-f0-9]{64}") String credencial){}
    public record QrAsistencia(@NotNull @Positive Long idSede,@NotNull @DecimalMin("-90") @DecimalMax("90") BigDecimal lat,@NotNull @DecimalMin("-180") @DecimalMax("180") BigDecimal lon,@NotNull @DecimalMin("1") @DecimalMax("80") BigDecimal precision){}
    public record Marcacion(@NotBlank @Pattern(regexp="[a-f0-9]{64}") String codigo,@NotBlank @Pattern(regexp="ENTRADA|SALIDA") String tipo,@NotNull @DecimalMin("-90") @DecimalMax("90") BigDecimal lat,@NotNull @DecimalMin("-180") @DecimalMax("180") BigDecimal lon,@NotNull @DecimalMin("1") @DecimalMax("80") BigDecimal precision){}
    public record ControlMotor(@NotNull Boolean habilitar,@NotBlank @Size(min=10,max=500) String motivo){}
    @PostMapping("/mfa/iniciar")
    @PreAuthorize("hasAuthority('ROLE_GERENCIA') or hasAuthority('ROLE_RRHH') or hasAuthority('ROLE_FINANZAS')")
    public Map<String,Object> iniciar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Inicio r){
        Object datos;
        try {
            datos=switch(r.accion()){
                case "ASESOR_INCIDENCIA_POLITICA" -> mapper.treeToValue(r.datos(),IncidenciasController.Politica.class);
                case "ASESOR_INCIDENCIA_DECIDIR" -> r.datos().has("idTrabajador")?mapper.treeToValue(r.datos(),IncidenciasController.DecisionTrabajador.class):mapper.treeToValue(r.datos(),IncidenciasController.Decision.class);
                case "ASESOR_RETENCION" -> mapper.treeToValue(r.datos(),PoliticaRetencionesController.Aprobar.class);
                case "ASESOR_RETENCION_CONFIGURAR" -> mapper.treeToValue(r.datos(),PoliticaRetencionesController.Borrador.class);
                case "ASESOR_POLITICA" -> mapper.treeToValue(r.datos(),Tasas.class);
                case "ASESOR_TASAS" -> r.datos().has("usarGeneral")?mapper.treeToValue(r.datos(),TasasPersonalizadas.class):mapper.treeToValue(r.datos(),Tasas.class);
                case "ASESOR_LABORAL" -> r.datos().has("contratoConfirmado")?mapper.treeToValue(r.datos(),ReclasificarExterno.class):r.datos().has("idTipoVinculoLaboral")?mapper.treeToValue(r.datos(),TransicionTrabajador.class):r.datos().has("idTrabajador")?mapper.treeToValue(r.datos(),RemuneracionTrabajador.class):mapper.treeToValue(r.datos(),Laboral.class);
                case "ASESOR_ALTA" -> throw new ResponseStatusException(HttpStatus.CONFLICT,"El alta independiente de asesores fue retirada. Registre el expediente desde Trabajadores.");
                case "ASESOR_APROBAR" -> mapper.treeToValue(r.datos(),Comision.class);
                case "ASESOR_REGULARIZAR" -> mapper.treeToValue(r.datos(),Regularizar.class);
                case "ASESOR_ACTIVAR" -> mapper.treeToValue(r.datos(),ControlMotor.class);
                case "ASESOR_SEDE" -> switch(r.datos().path("operacion").asText("")){
                    case "TERMINAL_ALTA" -> mapper.treeToValue(r.datos(),TerminalAlta.class);
                    case "TERMINAL_REVOCAR" -> mapper.treeToValue(r.datos(),TerminalRevocar.class);
                    case "SEDES_ASIGNAR" -> r.datos().has("idTrabajador")?mapper.treeToValue(r.datos(),SedesTrabajador.class):mapper.treeToValue(r.datos(),SedesAsignar.class);
                    case "" -> mapper.treeToValue(r.datos(),SedeAsistencia.class);
                    default -> throw new IllegalArgumentException();
                };
                case "ASESOR_RECUPERAR" -> mapper.treeToValue(r.datos(),DecisionRecuperacion.class);
                case "ASESOR_JORNADA" -> r.datos().has("idsTrabajadores")?mapper.treeToValue(r.datos(),JornadaTrabajadores.class):r.datos().has("idTrabajador")?mapper.treeToValue(r.datos(),JornadaTrabajador.class):r.datos().has("idsAsesores")?mapper.treeToValue(r.datos(),JornadaGlobal.class):mapper.treeToValue(r.datos(),Jornada.class);
                case "ASESOR_ASISTENCIA" -> r.datos().has("idTrabajador")?mapper.treeToValue(r.datos(),AsistenciaTrabajador.class):mapper.treeToValue(r.datos(),Asistencia.class);
                case "ASESOR_JUSTIFICAR" -> mapper.treeToValue(r.datos(),DecisionAsistencia.class);
                case "ASESOR_BONO" -> r.datos().has("idTrabajador")?mapper.treeToValue(r.datos(),BonoTrabajador.class):mapper.treeToValue(r.datos(),Bono.class);
                case "ASESOR_BONO_ANULAR" -> mapper.treeToValue(r.datos(),AnularBono.class);
                case "ASESOR_LIQ_REVISAR" -> r.datos().has("idTrabajador")?mapper.treeToValue(r.datos(),RevisarLiquidacionTrabajador.class):mapper.treeToValue(r.datos(),RevisarLiquidacion.class);
                case "ASESOR_LIQ_APROBAR","ASESOR_LIQ_ANULAR" -> mapper.treeToValue(r.datos(),DecisionLiquidacion.class);
                case "ASESOR_FIN_CUENTA" -> mapper.treeToValue(r.datos(),CuentaEgreso.class);
                case "ASESOR_FIN_REGISTRAR" -> mapper.treeToValue(r.datos(),RegistroFin.class);
                case "ASESOR_FIN_CONFIRMAR","ASESOR_FIN_RECHAZAR" -> mapper.treeToValue(r.datos(),DecisionFin.class);
                default -> throw new IllegalArgumentException();
            };
        }catch(Exception e){throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Datos de autorización inválidos.");}
        return mfa.iniciar(jwt,0,r.accion(),datos);
    }
    @PostMapping("/mfa/verificar")
    @PreAuthorize("hasAuthority('ROLE_GERENCIA') or hasAuthority('ROLE_RRHH') or hasAuthority('ROLE_FINANZAS')")
    public Map<String,Object> verificar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Codigo r){return mfa.verificar(jwt,r.challengeId(),r.codigo());}

    @GetMapping
    @PreAuthorize("hasAuthority('advisors.conditions_view')")
    public ResponseEntity<JsonNode> listar(@AuthenticationPrincipal Jwt jwt) {
        return privada(servicio.listar(actor(jwt)));
    }
    @PostMapping("/politicas")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> politica(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Tasas r,@RequestHeader(value="X-Commercial-Approval",required=false) String token) {
        if(r.idAsesor()!=null)throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"La política es general.");
        mfa.exigir(jwt,0,"ASESOR_POLITICA",r,token);
        return privada(servicio.politica(actor(jwt),r.desde(),r.tasaContado(),r.tasaFinanciada(),r.motivo()));
    }
    @PostMapping("/{id}/laboral")
    @PreAuthorize("hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> laboral(@AuthenticationPrincipal Jwt jwt,@PathVariable Long id,@Valid @RequestBody Laboral r,@RequestHeader(value="X-Commercial-Approval",required=false) String token) {
        throw new ResponseStatusException(HttpStatus.CONFLICT,"Gestione la condición económica desde Trabajadores. El formulario laboral comercial anterior es de solo consulta.");
    }
    @PostMapping("/externos")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> externo(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody AltaExterna r,@RequestHeader(value="X-Commercial-Approval",required=false) String token) {
        throw new ResponseStatusException(HttpStatus.CONFLICT,"El alta independiente de asesores fue retirada. Registre el expediente desde Trabajadores.");
    }
    @PostMapping("/{id}/externo")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> tasasExternas(@AuthenticationPrincipal Jwt jwt,@PathVariable Long id,@Valid @RequestBody Tasas r,@RequestHeader(value="X-Commercial-Approval",required=false) String token) {
        if(!id.equals(r.idAsesor()))throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Asesor no coincide.");
        mfa.exigir(jwt,0,"ASESOR_TASAS",r,token);
        return privada(servicio.externo(actor(jwt),id,r.desde(),r.tasaContado(),r.tasaFinanciada(),r.motivo()));
    }
    @PostMapping("/{id}/personalizada")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> tasaPersonalizada(@AuthenticationPrincipal Jwt jwt,@PathVariable Long id,@Valid @RequestBody TasasPersonalizadas r,@RequestHeader(value="X-Commercial-Approval",required=false) String token) {
        if(!id.equals(r.idAsesor()))throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Asesor no coincide.");
        mfa.exigir(jwt,0,"ASESOR_TASAS",r,token);
        return privada(servicio.personalizada(actor(jwt),id,r.desde(),r.usarGeneral(),r.tasaContado(),r.tasaFinanciada(),r.motivo()));
    }
    @GetMapping("/motor")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> motor(@AuthenticationPrincipal Jwt jwt){return privada(servicio.motor(actor(jwt)));}
    @PostMapping("/motor/configurar")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> configurarMotor(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody ControlMotor r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        if(!Boolean.TRUE.equals(r.habilitar()))throw new ResponseStatusException(HttpStatus.CONFLICT,"El motor debe permanecer activo.");
        mfa.exigir(jwt,0,"ASESOR_ACTIVAR",r,token);
        return privada(servicio.configurarMotor(actor(jwt),r.habilitar(),r.motivo()));
    }
    @PostMapping("/motor/regularizar")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> regularizar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Regularizar r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        throw new ResponseStatusException(HttpStatus.GONE,"La regularización histórica está cerrada.");
    }
    @GetMapping("/recuperaciones")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> recuperaciones(@AuthenticationPrincipal Jwt jwt){return privada(servicio.recuperaciones(actor(jwt)));}
    @GetMapping("/comisiones/{id}/anulaciones")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> historialAnulacion(@AuthenticationPrincipal Jwt jwt,@PathVariable Long id){return privada(servicio.historialAnulacion(actor(jwt),id));}
    @PostMapping("/recuperaciones/decidir")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> decidirRecuperacion(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody DecisionRecuperacion r,
        @RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_RECUPERAR",r,token);
        return privada(servicio.decidirRecuperacion(actor(jwt),r.idRecuperacion(),r.decision(),r.monto(),r.motivo()));
    }
    @GetMapping("/resumen")
    @PreAuthorize("hasAuthority('advisors.view')")
    public ResponseEntity<JsonNode> resumen(@AuthenticationPrincipal Jwt jwt){return privada(servicio.resumen(actor(jwt)));}
    @GetMapping("/asistencia")
    @PreAuthorize("hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> asistencia(@AuthenticationPrincipal Jwt jwt,@RequestParam LocalDate desde,@RequestParam LocalDate hasta){return privada(servicio.asistencia(actor(jwt),desde,hasta));}
    @PostMapping("/asistencia/jornada")
    @PreAuthorize("hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> jornada(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Jornada r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_JORNADA",r,token);
        return privada(servicio.jornada(actor(jwt),r.idAsesor(),r.desde(),r.minutos(),r.entradas(),r.salidas(),r.pausas(),r.divisor(),r.motivo()));
    }
    @PostMapping("/asistencia/jornada-global")
    @PreAuthorize("hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> jornadaGlobal(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody JornadaGlobal r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_JORNADA",r,token);
        return privada(servicio.jornadaGlobal(actor(jwt),r.idsAsesores(),r.desde(),r.minutos(),r.entradas(),r.salidas(),r.pausas(),r.divisor(),r.motivo()));
    }
    @PostMapping("/asistencia/registrar")
    @PreAuthorize("hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> registrarAsistencia(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Asistencia r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_ASISTENCIA",r,token);
        return privada(servicio.registrarAsistencia(actor(jwt),r.idAsesor(),r.fecha(),r.estado(),r.motivo()));
    }
    @PostMapping("/asistencia/decidir")
    @PreAuthorize("hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> decidirAsistencia(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody DecisionAsistencia r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_JUSTIFICAR",r,token);
        return privada(servicio.decidirAsistencia(actor(jwt),r.idAsistencia(),r.version(),r.estado(),r.motivo()));
    }
    @GetMapping("/rrhh-liquidaciones")
    @PreAuthorize("hasAuthority('advisors.labor_configure') and (hasAuthority('ROLE_RRHH') or hasAuthority('ROLE_GERENCIA'))")
    public ResponseEntity<JsonNode> liquidacionesTrabajadores(@AuthenticationPrincipal Jwt jwt,@RequestParam LocalDate periodo){return privada(servicio.liquidacionesTrabajadores(actor(jwt),periodo));}
    @GetMapping("/rrhh-liquidaciones/previsualizar")
    @PreAuthorize("hasAuthority('advisors.labor_configure') and (hasAuthority('ROLE_RRHH') or hasAuthority('ROLE_GERENCIA'))")
    public ResponseEntity<JsonNode> preliquidarTrabajador(@AuthenticationPrincipal Jwt jwt,@RequestParam Long idTrabajador,@RequestParam LocalDate periodo){return privada(servicio.preliquidarTrabajador(actor(jwt),idTrabajador,periodo));}
    @PostMapping("/rrhh-liquidaciones/bono")
    @PreAuthorize("hasAuthority('ROLE_GERENCIA') and hasAuthority('advisors.commercial_configure') and hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> bonoTrabajador(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody BonoTrabajador r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_BONO",r,token);
        return privada(servicio.bonoTrabajador(actor(jwt),r.idTrabajador(),r.periodo(),r.tipo(),r.nombre(),r.idMoneda(),r.monto(),r.motivo()));
    }
    @PostMapping("/rrhh-liquidaciones/bono/anular")
    @PreAuthorize("hasAuthority('ROLE_GERENCIA') and hasAuthority('advisors.commercial_configure') and hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> anularBonoTrabajador(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody AnularBono r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_BONO_ANULAR",r,token);
        return privada(servicio.anularBonoTrabajador(actor(jwt),r.idBono(),r.motivo()));
    }
    @PostMapping("/rrhh-liquidaciones/revisar")
    @PreAuthorize("hasAuthority('advisors.labor_configure') and (hasAuthority('ROLE_RRHH') or hasAuthority('ROLE_GERENCIA'))")
    public ResponseEntity<JsonNode> revisarLiquidacionTrabajador(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody RevisarLiquidacionTrabajador r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_LIQ_REVISAR",r,token);
        return privada(servicio.revisarLiquidacionTrabajador(actor(jwt),r.idTrabajador(),r.periodo(),r.huella(),r.motivo()));
    }
    @PostMapping("/rrhh-liquidaciones/decidir")
    @PreAuthorize("hasAuthority('ROLE_GERENCIA') and hasAuthority('advisors.commercial_configure') and hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> decidirLiquidacionTrabajador(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody DecisionLiquidacion r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"APROBAR".equals(r.accion())?"ASESOR_LIQ_APROBAR":"ASESOR_LIQ_ANULAR",r,token);
        return privada(servicio.decidirLiquidacionTrabajador(actor(jwt),r.idLiquidacion(),r.accion(),r.huella(),r.motivo()));
    }
    @GetMapping("/liquidaciones")
    @PreAuthorize("hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> liquidaciones(@AuthenticationPrincipal Jwt jwt,@RequestParam LocalDate periodo){return privada(servicio.liquidaciones(actor(jwt),periodo));}
    @GetMapping("/liquidaciones/previsualizar")
    @PreAuthorize("hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> preliquidar(@AuthenticationPrincipal Jwt jwt,@RequestParam Long idAsesor,@RequestParam LocalDate periodo){return privada(servicio.preliquidar(actor(jwt),idAsesor,periodo));}
    @PostMapping("/liquidaciones/bono")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> bono(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Bono r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_BONO",r,token);
        return privada(servicio.bono(actor(jwt),r.idAsesor(),r.periodo(),r.tipo(),r.nombre(),r.idMoneda(),r.monto(),r.meta(),r.motivo()));
    }
    @PostMapping("/liquidaciones/bono/anular")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> anularBono(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody AnularBono r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_BONO_ANULAR",r,token);
        return privada(servicio.anularBono(actor(jwt),r.idBono(),r.motivo()));
    }
    @PostMapping("/liquidaciones/revisar")
    @PreAuthorize("hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> revisarLiquidacion(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody RevisarLiquidacion r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_LIQ_REVISAR",r,token);
        return privada(servicio.revisarLiquidacion(actor(jwt),r.idAsesor(),r.periodo(),r.huella(),r.motivo()));
    }
    @PostMapping("/liquidaciones/decidir")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> decidirLiquidacion(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody DecisionLiquidacion r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"APROBAR".equals(r.accion())?"ASESOR_LIQ_APROBAR":"ASESOR_LIQ_ANULAR",r,token);
        return privada(servicio.decidirLiquidacion(actor(jwt),r.idLiquidacion(),r.accion(),r.huella(),r.motivo()));
    }
    @GetMapping("/finanzas")
    @PreAuthorize("hasAuthority('finance.view')")
    public ResponseEntity<JsonNode> finanzas(@AuthenticationPrincipal Jwt jwt){return privada(servicio.finanzas(actor(jwt)));}
    @PostMapping("/finanzas/cuenta")
    @PreAuthorize("hasAuthority('ROLE_GERENCIA') and hasAuthority('finance.edit') and hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> cuentaEgreso(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody CuentaEgreso r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_FIN_CUENTA",r,token);
        return privada(servicio.cuentaEgreso(actor(jwt),r.idCuenta(),r.habilitar(),r.motivo()));
    }
    @PostMapping("/finanzas/evidencia")
    @PreAuthorize("hasAuthority('finance.create')")
    public ResponseEntity<JsonNode> evidenciaFin(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody EvidenciaFin r){
        return privada(servicio.evidenciaFin(actor(jwt),r.tipo(),r.origen(),r.nombre(),r.mime(),r.base64()));
    }
    @GetMapping("/finanzas/evidencia/{id}")
    @PreAuthorize("hasAuthority('finance.view')")
    public ResponseEntity<byte[]> descargarEvidenciaFin(@AuthenticationPrincipal Jwt jwt,@PathVariable Long id){
        JsonNode r=servicio.leerEvidenciaFin(actor(jwt),id);
        byte[] bytes=Base64.getMimeDecoder().decode(r.path("base64").asString());
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
            .header("Content-Disposition","attachment; filename=Comprobante-ASE-FIN-"+id+".bin")
            .header("X-Content-Type-Options","nosniff")
            .contentType(org.springframework.http.MediaType.APPLICATION_OCTET_STREAM).body(bytes);
    }
    @PostMapping("/finanzas/registrar")
    @PreAuthorize("hasAuthority('finance.create')")
    public ResponseEntity<JsonNode> registrarFin(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody RegistroFin r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_FIN_REGISTRAR",r,token);
        return privada(servicio.registrarFin(actor(jwt),r.tipo(),r.origen(),r.idCuenta(),r.fecha(),r.referencia(),r.monto(),r.idEvidencia(),r.huella(),r.motivo()));
    }
    @PostMapping("/finanzas/decidir")
    @PreAuthorize("hasAuthority('finance.edit')")
    public ResponseEntity<JsonNode> decidirFin(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody DecisionFin r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"CONFIRMAR".equals(r.accion())?"ASESOR_FIN_CONFIRMAR":"ASESOR_FIN_RECHAZAR",r,token);
        return privada(servicio.decidirFin(actor(jwt),r.id(),r.accion(),r.motivo()));
    }
    @GetMapping("/reportes")
    @PreAuthorize("hasAuthority('advisors.view')")
    public ResponseEntity<JsonNode> reportes(@AuthenticationPrincipal Jwt jwt,@RequestParam LocalDate desde,@RequestParam LocalDate hasta,@RequestParam(required=false) Long idAsesor){
        return privada(servicio.reportes(actor(jwt),desde,hasta,idAsesor));
    }
    @GetMapping("/avisos")
    @PreAuthorize("hasAuthority('advisors.labor_configure') or hasAuthority('advisors.commercial_configure') or (hasAuthority('finance.view') and hasAuthority('finance.edit'))")
    public ResponseEntity<JsonNode> avisos(@AuthenticationPrincipal Jwt jwt){return privada(servicio.avisos(actor(jwt)));}
    @GetMapping("/marcaciones/mias")
    @PreAuthorize("hasAuthority('hr.attendance_self')")
    public ResponseEntity<JsonNode> miAsistencia(@AuthenticationPrincipal Jwt jwt){return privada(servicio.miAsistencia(actor(jwt)));}
    @GetMapping("/marcaciones/control")
    @PreAuthorize("hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> controlMarcaciones(@AuthenticationPrincipal Jwt jwt,@RequestParam LocalDate fecha){return privada(servicio.controlMarcaciones(actor(jwt),fecha));}
    @PostMapping("/marcaciones/sede")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> sede(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody SedeAsistencia r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_SEDE",r,token);
        return privada(servicio.sede(actor(jwt),r.id(),r.nombre(),r.lat(),r.lon(),r.radio(),r.precision(),r.activa(),r.motivo()));
    }
    @GetMapping("/marcaciones/terminales")
    @PreAuthorize("hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> terminales(@AuthenticationPrincipal Jwt jwt){return privada(servicio.terminales(actor(jwt)));}
    @PostMapping("/marcaciones/terminales/alta")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> terminalAlta(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody TerminalAlta r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_SEDE",r,token);return privada(servicio.terminalAlta(actor(jwt),r.idSede(),r.nombre(),r.huella(),r.motivo()));
    }
    @PostMapping("/marcaciones/terminales/revocar")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> terminalRevocar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody TerminalRevocar r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_SEDE",r,token);return privada(servicio.terminalRevocar(actor(jwt),r.idTerminal(),r.motivo()));
    }
    @GetMapping("/marcaciones/rrhh-sedes")
    @PreAuthorize("hasAuthority('advisors.labor_configure') and (hasAuthority('ROLE_RRHH') or hasAuthority('ROLE_GERENCIA'))")
    public ResponseEntity<JsonNode> sedesTrabajadores(@AuthenticationPrincipal Jwt jwt){return privada(servicio.sedesTrabajadores(actor(jwt)));}
    @PostMapping("/marcaciones/rrhh-sedes")
    @PreAuthorize("hasAuthority('ROLE_GERENCIA') and hasAuthority('advisors.labor_configure') and hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> sedesTrabajadorAsignar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody SedesTrabajador r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_SEDE",r,token);
        return privada(servicio.sedesTrabajadorAsignar(actor(jwt),r.idTrabajador(),r.versionEsperada(),r.modo(),r.sedes(),r.motivo()));
    }
    @PostMapping("/marcaciones/sedes-asignar")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> sedesAsignar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody SedesAsignar r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_SEDE",r,token);return privada(servicio.sedesAsignar(actor(jwt),r.idAsesor(),r.modo(),r.sedes(),r.motivo()));
    }
    @PostMapping("/marcaciones/qr-terminal")
    @PreAuthorize("hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> qrTerminal(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody QrTerminal r){return privada(servicio.qrTerminal(actor(jwt),r.idTerminal(),r.credencial()));}
    @PostMapping("/marcaciones/qr")
    @PreAuthorize("hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> qr(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody QrAsistencia r){return privada(servicio.qr(actor(jwt),r.idSede(),r.lat(),r.lon(),r.precision()));}
    @PostMapping("/marcaciones/marcar")
    @PreAuthorize("hasAuthority('hr.attendance_self')")
    public ResponseEntity<JsonNode> marcar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Marcacion r){return privada(servicio.marcar(actor(jwt),r.codigo(),r.tipo(),r.lat(),r.lon(),r.precision()));}
    @PostMapping("/marcaciones/validar")
    @PreAuthorize("hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> validarMarcaciones(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Asistencia r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_ASISTENCIA",r,token);
        return privada(servicio.validarMarcaciones(actor(jwt),r.idAsesor(),r.fecha(),r.estado(),r.motivo()));
    }
    @PostMapping("/rrhh-remuneraciones/reclasificar-externo")
    @PreAuthorize("hasAuthority('ROLE_GERENCIA') and hasAuthority('hr.edit') and hasAuthority('advisors.labor_configure') and hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> reclasificarExterno(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody ReclasificarExterno r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_LABORAL",r,token);
        return privada(servicio.reclasificarExterno(actor(jwt),r.idTrabajador(),r.idAsesor(),r.desde(),r.tasaContado(),r.tasaFinanciada(),r.contratoConfirmado(),r.motivo()));
    }
    @PostMapping("/rrhh-remuneraciones/transicion")
    @PreAuthorize("hasAuthority('ROLE_GERENCIA') and hasAuthority('hr.edit') and hasAuthority('advisors.labor_configure') and hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> transicionTrabajador(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody TransicionTrabajador r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_LABORAL",r,token);
        return privada(servicio.transicionTrabajador(actor(jwt),r.idTrabajador(),r.idCondicionEsperada(),r.desde(),r.idHorario(),r.idTipoVinculoLaboral(),r.motivo(),r.condicionEconomica()));
    }
    @GetMapping("/rrhh-remuneraciones")
    @PreAuthorize("hasAuthority('hr.view') and hasAuthority('advisors.labor_configure') and (hasAuthority('ROLE_RRHH') or hasAuthority('ROLE_GERENCIA'))")
    public ResponseEntity<JsonNode> remuneraciones(@AuthenticationPrincipal Jwt jwt){return privada(servicio.remuneracionesTrabajadores(actor(jwt)));}
    @PostMapping("/rrhh-remuneraciones")
    @PreAuthorize("hasAuthority('hr.edit') and hasAuthority('advisors.labor_configure') and (hasAuthority('ROLE_RRHH') or hasAuthority('ROLE_GERENCIA'))")
    public ResponseEntity<JsonNode> versionRemuneracion(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody RemuneracionTrabajador r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_LABORAL",r,token);
        return privada(servicio.versionRemuneracion(actor(jwt),r.idTrabajador(),r.idCondicionEsperada(),r.desde(),r.idHorario(),r.motivo(),r.condicionEconomica()));
    }
    @GetMapping("/rrhh-asistencia")
    @PreAuthorize("hasAuthority('advisors.labor_configure') and (hasAuthority('ROLE_RRHH') or hasAuthority('ROLE_GERENCIA'))")
    public ResponseEntity<JsonNode> asistenciaTrabajadores(@AuthenticationPrincipal Jwt jwt,@RequestParam LocalDate desde,@RequestParam LocalDate hasta){return privada(servicio.asistenciaTrabajadores(actor(jwt),desde,hasta));}
    @PostMapping("/rrhh-asistencia/jornada")
    @PreAuthorize("hasAuthority('advisors.labor_configure') and (hasAuthority('ROLE_RRHH') or hasAuthority('ROLE_GERENCIA'))")
    public ResponseEntity<JsonNode> jornadaTrabajador(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody JornadaTrabajador r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){mfa.exigir(jwt,0,"ASESOR_JORNADA",r,token);return privada(servicio.jornadaTrabajador(actor(jwt),r.idTrabajador(),r.desde(),r.minutos(),r.entradas(),r.salidas(),r.pausas(),r.divisor(),r.motivo()));}
    @PostMapping("/rrhh-asistencia/jornada-global")
    @PreAuthorize("hasAuthority('advisors.labor_configure') and (hasAuthority('ROLE_RRHH') or hasAuthority('ROLE_GERENCIA'))")
    public ResponseEntity<JsonNode> jornadaTrabajadores(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody JornadaTrabajadores r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){mfa.exigir(jwt,0,"ASESOR_JORNADA",r,token);return privada(servicio.jornadaTrabajadores(actor(jwt),r.idsTrabajadores(),r.desde(),r.minutos(),r.entradas(),r.salidas(),r.pausas(),r.divisor(),r.motivo()));}
    @PostMapping("/rrhh-asistencia/decidir")
    @PreAuthorize("hasAuthority('advisors.labor_configure') and (hasAuthority('ROLE_RRHH') or hasAuthority('ROLE_GERENCIA'))")
    public ResponseEntity<JsonNode> decidirAsistenciaTrabajador(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody DecisionAsistencia r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){mfa.exigir(jwt,0,"ASESOR_JUSTIFICAR",r,token);return privada(servicio.decidirAsistencia(actor(jwt),r.idAsistencia(),r.version(),r.estado(),r.motivo()));}
    @PostMapping("/marcaciones/validar-trabajador")
    @PreAuthorize("hasAuthority('advisors.labor_configure') and (hasAuthority('ROLE_RRHH') or hasAuthority('ROLE_GERENCIA'))")
    public ResponseEntity<JsonNode> validarTrabajador(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody AsistenciaTrabajador r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){mfa.exigir(jwt,0,"ASESOR_ASISTENCIA",r,token);return privada(servicio.validarTrabajador(actor(jwt),r.idTrabajador(),r.fecha(),r.estado(),r.motivo()));}
    private static ResponseEntity<JsonNode> privada(JsonNode resultado){
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(resultado);
    }
    static long actor(Jwt jwt) {
        try {
            if(jwt==null)throw new NumberFormatException();
            long id=Long.parseLong(jwt.getSubject());
            if(id<=0)throw new NumberFormatException();
            return id;
        } catch(NumberFormatException ex){throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,"Identidad de usuario inválida.");}
    }
}
