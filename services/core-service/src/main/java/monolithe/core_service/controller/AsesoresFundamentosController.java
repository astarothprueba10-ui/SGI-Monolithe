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
    public record Laboral(@NotNull @Positive Long idAsesor,@NotNull LocalDate desde,
        @NotNull @DecimalMin("0.01") @Digits(integer=12,fraction=2) BigDecimal sueldo,
        @NotNull @Positive Integer idMoneda,@NotNull @Positive Long idHorario,
        @NotBlank @Pattern(regexp="INTERNO") String tipo,
        @NotBlank @Pattern(regexp="GENERAL|PERSONALIZADA|SUELDO_FIJO") String esquema,
        @DecimalMin("0") @DecimalMax("100") @Digits(integer=3,fraction=4) BigDecimal tasaContado,
        @DecimalMin("0") @DecimalMax("100") @Digits(integer=3,fraction=4) BigDecimal tasaFinanciada,
        @NotBlank @Size(min=5,max=500) String motivo) {}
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
    public record ControlMotor(@NotNull Boolean habilitar,@NotBlank @Size(min=10,max=500) String motivo){}
    @PostMapping("/mfa/iniciar")
    @PreAuthorize("hasAuthority('ROLE_GERENCIA') or hasAuthority('ROLE_RRHH')")
    public Map<String,Object> iniciar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Inicio r){
        Object datos;
        try {
            datos=switch(r.accion()){
                case "ASESOR_POLITICA","ASESOR_TASAS" -> mapper.treeToValue(r.datos(),Tasas.class);
                case "ASESOR_LABORAL" -> mapper.treeToValue(r.datos(),Laboral.class);
                case "ASESOR_ALTA" -> mapper.treeToValue(r.datos(),AltaExterna.class);
                case "ASESOR_APROBAR" -> mapper.treeToValue(r.datos(),Comision.class);
                case "ASESOR_REGULARIZAR" -> mapper.treeToValue(r.datos(),Regularizar.class);
                case "ASESOR_ACTIVAR" -> mapper.treeToValue(r.datos(),ControlMotor.class);
                case "ASESOR_RECUPERAR" -> mapper.treeToValue(r.datos(),DecisionRecuperacion.class);
                default -> throw new IllegalArgumentException();
            };
        }catch(Exception e){throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Datos de autorización inválidos.");}
        return mfa.iniciar(jwt,0,r.accion(),datos);
    }
    @PostMapping("/mfa/verificar")
    @PreAuthorize("hasAuthority('ROLE_GERENCIA') or hasAuthority('ROLE_RRHH')")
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
        if(!id.equals(r.idAsesor()))throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Asesor no coincide.");
        mfa.exigir(jwt,0,"ASESOR_LABORAL",r,token);
        return privada(servicio.laboral(actor(jwt),id,r.desde(),r.sueldo(),r.idMoneda(),r.idHorario(),r.esquema(),r.tasaContado(),r.tasaFinanciada(),r.motivo()));
    }
    @PostMapping("/externos")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> externo(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody AltaExterna r,@RequestHeader(value="X-Commercial-Approval",required=false) String token) {
        mfa.exigir(jwt,0,"ASESOR_ALTA",r,token);
        return privada(servicio.altaExterna(actor(jwt),r.idPersona(),r.nombre(),r.motivo()));
    }
    @PostMapping("/{id}/externo")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> tasasExternas(@AuthenticationPrincipal Jwt jwt,@PathVariable Long id,@Valid @RequestBody Tasas r,@RequestHeader(value="X-Commercial-Approval",required=false) String token) {
        if(!id.equals(r.idAsesor()))throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Asesor no coincide.");
        mfa.exigir(jwt,0,"ASESOR_TASAS",r,token);
        return privada(servicio.externo(actor(jwt),id,r.desde(),r.tasaContado(),r.tasaFinanciada(),r.motivo()));
    }
    @GetMapping("/motor")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> motor(@AuthenticationPrincipal Jwt jwt){return privada(servicio.motor(actor(jwt)));}
    @PostMapping("/motor/configurar")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> configurarMotor(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody ControlMotor r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_ACTIVAR",r,token);
        return privada(servicio.configurarMotor(actor(jwt),r.habilitar(),r.motivo()));
    }
    @PostMapping("/motor/regularizar")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> regularizar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Regularizar r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
        mfa.exigir(jwt,0,"ASESOR_REGULARIZAR",r,token);
        return privada(servicio.regularizar(actor(jwt),r.idVenta(),r.motivo(),r.sinPagoPrevio(),r.huella()));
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
