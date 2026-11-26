# OmniBridge (Gnosis Chain ↔ Ethereum) — segunda pasada de auditoría

**Fecha:** 2026-11-26 · **Target:** `gnosischain/omnibridge` @ `009202c` (= este fork) · **Método:** clonado de repos de la fundación + lectura del código/configuración + PoC local sin RPC.

---

## 1. Resumen ejecutivo

| # | Hallazgo | Severidad | Estado en el código auditado |
|---|----------|-----------|------------------------------|
| **H-1** | *Gas starvation* del callback del receptor (`_receiverCallback`) → WETH de terceros queda atrapado en `WETHOmnibridgeRouter` y el mensaje se marca como ejecutado | **Crítico** (congelación irreversible de fondos ajenos, permissionless) | **Corregido** en `009202c` (commit `2438b62`) y **desplegado** (`0x00e709…`, `0x992685…`). No es un bug abierto; se incluye la reproducción local que confirma el fix. |
| **H-2** | `ForeignOmnibridge.migrateTo_3_3_0(address,address)` **sin control de acceso**: cualquiera puede reemplazar el *token factory*, apuntar la "interest implementation" de USDC/USDT a un contrato propio y hacer que el mediador le transfiera el excedente sobre el *minCash* | **Crítico condicional** (robo directo de USDC/USDT de terceros si el flag one-shot no está consumido) | **Abierto en el código** (asimetría con `HomeOmnibridge`, que sí tiene `require(msg.sender == address(this))`). Explotabilidad en producción depende de **un slot de storage** (§4). |
| **H-3** | `InterestConnector.invest(address)` es permissionless | Informativo | Sin pérdida de fondos: mueve sólo el exceso contable hacia la implementación *whitelisteada por el owner*. Analizado y descartado como crítico. |
| **H-4** | `_receiverCallback` rechaza también a un callee que se autorevierte quemando todo el gas (falso positivo del umbral `/63`) | Informativo | El mensaje queda *fallido pero recuperable* (`requestFailedMessageFix`), no se pierden fondos. |

No se encontró ningún otro bug que cumpla los 4 criterios (código de producción + permissionless + configuración real + PoC con PnL positivo) en los ~4.000 LOC de `contracts/`, ni en el AMB (TokenBridge v6.0.0) en lo relativo a ejecución/validación de mensajes.

---

## 2. Requisito previo: fundación, repos y despliegue

### 2.1 Organizaciones enumeradas

| Org / espacio | Rol en el stack | Repos relevantes |
|---|---|---|
| `gnosischain` (Gnosis Chain) | **fundación dueña del despliegue productivo** (Home = Gnosis, Foreign = Ethereum) | `omnibridge` (mediadores), `tokenbridge` (monorepo: oracle, monitor, deployment), `bridge-validator` (relayer), `documentation` |
| `crosschain-alliance` | equipo que mantiene AMB/OmniBridge + Hashi | `tokenbridge-contracts` (AMB v6 + Hashi), `tokenbridge-contracts-migration-tests`, `hashi-*` |
| `poanetwork` (POA Network) | autor original del TokenBridge/OmniBridge | `omnibridge` (v1.1.0, base de este código), `tokenbridge`, `tokenbridge-contracts` |
| docs/exploradores | parámetros de producción | `docs.gnosischain.com` (bridge), Etherscan/Gnosisscan (verificación de bytecode, referenciada en `verify.sh` y `docs/basicomnibridge-fix.md`) |

### 2.2 Clones y commits exactos

| Repo | Commit | Uso |
|---|---|---|
| `gnosischain/omnibridge` (== este fork) | `009202cf2b9eeccbeabaa34d815fea76b88f4dea` (`master`) | **fuente de verdad del código auditado** |
| `poanetwork/omnibridge` | `c814f686487c50462b132b9691fd77cc2de237d3` (v1.1.0) | diff semántico contra el que se derivó el código desplegado |
| `poanetwork/tokenbridge-contracts` | `908a48107919d4ab127f9af07d44d47eac91547e` (v6.0.0) | AMB (ejecución de mensajes, firmas, `processMessage`) |
| `crosschain-alliance/tokenbridge-contracts` | `4787340` (Hashi integration) | estado actual del AMB |
| `poanetwork/tokenbridge` (monorepo) | `961b12b9f3545830a04044e109762277efcea6ef` | oracle/monitor/deployment, auditorías históricas (`audit/*.pdf`) |
| `gnosischain/tokenbridge` | `19804a8435e14a723792715cda594b08a43ca5b3` | monorepo vigente |
| `gnosischain/bridge-validator` | `44284a4b06245ba63685bd4903177381e70b6f3b` | relayer (rol privilegiado; sólo se enumeró) |

Submodules: `lib/forge-std` (v1.7.6, según AGENT.md). No hay Git LFS en el repo. **Ningún repo necesario quedó bloqueado** (no hay repos privados en la ruta in-scope).

### 2.3 Despliegue y parámetros mapeados (leídos de `AGENT.md`, `deploy/`, `docs/`, `script/`, `test-e2e/`)

Home = Gnosis Chain (100), Foreign = Ethereum (1). Ambos AMB con Hashi `IS_ENABLED=true`, `IS_MANDATORY=false` → la ejecución depende **sólo** de 4-de-7 firmas de validador.

| Contrato | Cadena | Address | Implementación | Parámetros |
|---|---|---|---|---|
| AMB proxy | Ethereum | `0x4C36d2919e407f0Cc2Ee3c993ccF8ac26d9CE64e` | `0x098f51bd…1316` | `maxGasPerTx` 4.000.000 |
| Validador AMB | Ethereum | `0xed84a648b3c51432ad0fD1C2cD2C45677E9d4064` | — | 4 de 7 |
| **ForeignOmnibridge** | Ethereum | `0x88ad09518695c6c3712AC10a214bE5109a655671` | `0x8eB3b7D8…E347` (v6, pre-fix) → **`0x00e7097e9c1ce7121fc466ff31a7c742d5a26ea2` (v7, con fix)** | `requestGasLimit` 2.000.000 |
| TokenFactory | Ethereum | `0x71d5ba4e37de72415F685490B684538Aae8f0424` | — | imagen ERC677 |
| AMB proxy | Gnosis | `0x75Df5AF045d91108662D8080fD1FEFAd6aA0bb59` | `0xA0335359…03D7` | `maxGasPerTx` 2.000.000 |
| Validador AMB | Gnosis | `0xA280feD8D7CaD9a76C8b50cA5c33c2534fFa5008` | — | 4 de 7 |
| **HomeOmnibridge** | Gnosis | `0xf6A78083ca3e2a662D6dd1703c939c8aCE2e268d` | `0x2dbdCC6C…Af92` (v8) → **`0x992685a4117a5c217f3a0e33f735565ad132b12a` (v9, con fix)** | gas limit manager `0x68A3…A3ED`, default 600.000 |
| FeeManager (sólo home) | Gnosis | — | — | fee home→foreign y foreign→home |
| WETH | Ethereum | `0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2` | — | puenteado como `0x6A02…f6e1` en Gnosis |

Los dos mediadores se apuntan mutuamente (`mediatorContractOnOtherSide`) y comparten los mismos 7 validadores.

---

## 3. H-1 — *Gas starvation* del callback (Crítico, **ya corregido y desplegado**)

### 3.1 Ubicación

- `contracts/upgradeable_contracts/BasicOmnibridge.sol:416-438` (`_receiverCallback`), commit `009202c`.
- Versión vulnerable: `poanetwork/omnibridge@c814f68` líneas 464-473; desplegada en `ForeignOmnibridge 0x8eB3b7D8498a6716904577b2579e1c313d48E347` y `HomeOmnibridge 0x2dbdCC6CAd1a5a11FD6337244407bC06162aAf92`.
- Entradas permissionless: `ForeignAMB.executeSignatures`, `safeExecuteSignaturesWithGasLimit(data, sigs, _gas)`, `safeExecuteSignaturesWithAutoGasLimit` (`tokenbridge-contracts`, `BasicForeignAMB.sol:15-72`).

### 3.2 Por qué era explotable

En la versión desplegada el resultado del callback se descartaba:

```solidity
if (Address.isContract(_recipient)) {
    _recipient.call(abi.encodeWithSelector(IERC20Receiver.onTokenBridged.selector, _token, _value, _data));
}
```

`_handleTokens` ya había transferido el WETH al `WETHOmnibridgeRouter` antes del callback; si `onTokenBridged` (que hace `WETH.withdraw` + envío de ETH) se queda sin gas, el mediador **retorna con éxito** y el AMB marca el mensaje como ejecutado. Cualquiera puede elegir el gas (`_gas` en `safeExecuteSignaturesWithGasLimit`, o el `gasLimit` de la cabecera en `executeSignatures`), porque las firmas autorizan el mensaje, no el remitente.

### 3.3 PoC ejecutada (local, sin fork)

`poc/poc1.js` despliega el mediador Foreign + `WETHOmnibridgeRouter` + `MockAMB` (que reproduce `_passMessage`, el precheck EIP-150 `gasleft()*63/64 > _gas`, y el registro de mensajes fallidos) y barre el gas que el atacante cede al mediador.

```
$ node poc1.js prefix     # código de la implementación desplegada v6
      G     tx       router(WETH) mediator(WETH) recipient(ETH)  outcome
  110000 revert   0          100          0              reverts
  115000 ok       100        0            0              GRIEF: WETH stranded in router, message burnt
  ...
  155000 ok       100        0            0              GRIEF: WETH stranded in router, message burnt
  160000 ok       0          0            100            delivered
== 2) executeSignatures (gas de la cabecera) ==
   headerGas=115000 tx=ok relayedMessages=true messageCallStatus=true
   failedMessageReceiver=0x0000…0000 router=100 WETH mediator=0 WETH recipient=0 ETH
   requestFailedMessageFix(msgId): REVERTED -> no rollback path for this message
RESULT[prefix]: VULNERABLE - 9 gas values in [115000, 155000] settle the claim with
               100 WETH stranded in the router and 0 ETH delivered
```

Balance del atacante: **0** (gasta sólo gas). Impacto: **100 WETH del usuario congelados en el router**, mensaje consumido, `requestFailedMessageFix` imposible (`messageCallStatus == true`) → *congelación irreversible de fondos de terceros*, que es el segundo supuesto del objetivo (§OBJETIVO: “comprometer/congelar/desafasar irreversiblemente la contabilidad de fondos ajenos”). Sólo el owner del router puede rescatarlos (`claimTokens`, `WETHOmnibridgeRouter.sol:86`), es decir, deja de ser permissionless para recuperar.

### 3.4 Estado tras el fix (verificado)

```
$ node poc1.js current    # este repositorio, 009202c
RESULT[current]: no grief window: the mediator reverts whenever the callback cannot finish
   headerGas=120000 tx=ok relayedMessages=true messageCallStatus=false
   failedMessageReceiver=0x78B5…6DD5 router=0 WETH mediator=100 WETH recipient=0 ETH
   requestFailedMessageFix(msgId): accepted -> home side will return the tokens to the sender
```

El guard `require(gasleft() > gasBefore / 63, "callback out of gas")` distingue OOG (consume los 63/64 que EIP-150 le cedió) de un revert propio, y en ambos caminos del AMB los fondos quedan en el mediador y el mensaje es recuperable. **No lo reporto como crítico abierto.**

> **Acción de verificación pendiente para el equipo (no verificable sin RPC):** confirmar que `proxy.implementation()` es `0x00e7097e…` (Ethereum) y `0x992685a4…` (Gnosis). Si algún proxy sigue en `0x8eB3…`/`0x2dbd…`, H-1 está vivo.

---

## 4. H-2 — Inicializador *one-shot* sin control de acceso en `ForeignOmnibridge.migrateTo_3_3_0` (**crítico condicional, abierto**)

### 4.1 Ubicación exacta

`contracts/upgradeable_contracts/ForeignOmnibridge.sol:63-101`, commit `009202c`
(selector `0xd814b1d7`, presente también en el bytecode desplegado — el dispatch table de
`0x00e7097e9c1ce7121fc466ff31a7c742d5a26ea2` incluye `d814b1d7`, ver `docs/basicomnibridge-fix.md:163`):

```solidity
// contracts/upgradeable_contracts/ForeignOmnibridge.sol:63-101  (009202c)
function migrateTo_3_3_0(address _tokenFactory, address _interestImplementation) external {
    bytes32 upgradeStorage = 0xd814b1d787b8a2d93a1c320d66800a58a03ed3bf12b285ec5ec1e0e26d6550cc; // keccak256(abi.encodePacked('migrateTo_3_3_0(address,address)'))
    require(!boolStorage[upgradeStorage]);           // (A) única defensa: flag one-shot

    //  ← AQUÍ FALTA: require(msg.sender == address(this));  (HomeOmnibridge.sol:84 sí lo tiene)

    _setTokenFactory(_tokenFactory);                // (B) factory arbitraria (sólo Address.isContract)

    // required for Tornado Cash operations
    _setRequestGasLimit(2000000);                   // (C) gas limit del mediador

    // USDC
    address token = address(0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48);
    uint256 minCash = 2500000 * 1000000; // 2'500'000 USDC
    _setInterestImplementation(token, _interestImplementation);  // (D) sólo exige isInterestSupported(token)==true
    _setMinCashThreshold(token, minCash);

    uint256 balance = mediatorBalance(token);
    require(balance > minCash);                     // (E) mínimo, no máximo
    uint256 amount = balance - minCash;

    IERC20(token).safeTransfer(_interestImplementation, amount);        // (F) TRANSFIERE al atacante
    IInterestImplementation(_interestImplementation).invest(token, amount);

    // USDT
    token = address(0xdAC17F958D2ee523a2206206994597C13D831ec7);
    minCash = 750000 * 1000000; // 750'000 USDT
    _setInterestImplementation(token, _interestImplementation);
    _setMinCashThreshold(token, minCash);

    balance = mediatorBalance(token);
    require(balance > minCash);
    amount = balance - minCash;

    IERC20(token).safeTransfer(_interestImplementation, amount);
    IInterestImplementation(_interestImplementation).invest(token, amount);

    boolStorage[upgradeStorage] = true;
}
```

Asimetría con `HomeOmnibridge.migrateTo_3_3_0` (`HomeOmnibridge.sol:75-96`, el `require` está en la línea 84), que sí hace
`require(msg.sender == address(this))` además del flag. La función sólo puede invocarse vía
`upgradeToAndCall` en el lado Home; en el lado Foreign la invoca cualquier EOA.

### 4.2 Defensas actuales y por qué no frenan el ataque

| Posible defensa | Por qué no aplica |
|---|---|
| `require(!boolStorage[upgradeStorage])` | Sólo bloquea *repeticiones*. Si el flag no se consumió (p. ej. porque el interés se habilitó con `InterestConnector.initializeInterest` (`:37`), `onlyOwner`, que existe como alternativa), la función está abierta para siempre. |
| `_setInterestImplementation` exige `isInterestSupported(token)` | Lo satisface un contrato del atacante con `function isInterestSupported(address) external pure returns (bool) { return true; }`. |
| `require(balance > minCash)` | Es un mínimo, no un máximo: el atacante se lleva exactamente `balance − minCash`. |
| `_setTokenFactory` exige `Address.isContract` | El atacante despliega su propia factory trivial. |
| `mediatorBalance` no se actualiza | Agrava el daño: la contabilidad sigue diciendo que el mediador tiene 10 M USDC mientras los tokens ya no están → las retiradas legítimas foreign→home de USDC revierten o se pagan con el *minCash* de otros usuarios. |

### 4.3 Condiciones de configuración (leídas del repo) que habilitan el fallo

1. `boolStorage[keccak256('migrateTo_3_3_0(address,address)')] == false` en el proxy `0x88ad…5671`.
   `boolStorage` es el mapping #4 de `EternalStorage` (`uintStorage`=0, `stringStorage`=1, `addressStorage`=2, `bytesStorage`=3, `boolStorage`=4) → slot:
   `keccak256(abi.encode(0xd814b1d787b8a2d93a1c320d66800a58a03ed3bf12b285ec5ec1e0e26d6550cc, uint256(4))) = 0x612ef5ed0e5e2bed1afa8019b1ae0542ab321409196a5627628d39f86fff869a`.
2. `mediatorBalance(USDC) > 2_500_000e6` **y** `mediatorBalance(USDT) > 750_000e6` (los umbrales están hardcodeados en el código).
3. `maxGasPerTx >= 2_000_000` en el AMB Foreign (cierto: 4.000.000).

**Verificación exacta (una lectura, sin ejecutar nada):**

```bash
cast storage 0x88ad09518695c6c3712AC10a214bE5109a655671 \
  0x612ef5ed0e5e2bed1afa8019b1ae0542ab321409196a5627628d39f86fff869a
# 0x…00 → la migración nunca se ejecutó  → H-2 es un CRÍTICO VIVO
# 0x…01 → flag consumido                 → código muerto (aun así debe eliminarse)
```

Cross-check sin efectos: `eth_call` de `migrateTo_3_3_0(factoryReal, X)` donde `X` es cualquier
contrato que devuelva `isInterestSupported()==true` — si no revierte en el flag, la simulación
llega a transferir (basta con inspeccionar el trace; `eth_call` no persiste estado).

### 4.4 PoC ejecutada

`poc/poc2.js` — despliegue real de `ForeignOmnibridge` tras `EternalStorageProxy`, USDC/USDT
*mocks* colocados en las direcciones hardcodeadas (`evm_setAccountCode`), 10 M USDC y 3 M USDT
puenteados por un usuario normal, y **una única tx desde un EOA atacante sin rol alguno**:

```
$ node poc2.js
USDC mock installed at 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48 (decimals=6)
mediatorBalance(USDC) = 10000000 USDC        mediator USDC balance = 10000000 USDC
mediatorBalance(USDT) = 3000000 USDT         mediator USDT balance = 3000000 USDT
requestGasLimit       = 500000
attacker EOA 0xff672C7773BFD598Ad467f245bbD95f3427D5e39
  dry-run call: ok
calling migrateTo_3_3_0(factory=0xcB78…D4dE, interestImpl=0xB68E…d780) from the attacker EOA...
  tx succeeded (status true), gas used 214260
  USDC moved to the attacker's contract: 7500000 USDC (was 0)
  mediator USDC balance now           : 2500000 USDC
  USDT moved to the attacker's contract: 2250000 USDT
  mediator USDT balance now           : 750000 USDT
  mediatorBalance(USDC) accounting     : 10000000 USDC (unchanged)
  requestGasLimit now                  : 2000000 (set by the attacker)
  tokenFactory now                     : 0xcB78663AF0d93762986a55D823C2216bc310D4dE
  interestImplementation(USDC) now     : 0xB68E9f8393dcDd3979EF120E839525ded754d780
  attacker EOA USDC after sweep        : 7500000 USDC
  attacker EOA USDT after sweep        : 2250000 USDT
  second migrateTo_3_3_0 call          : reverted (one-shot flag already set)
  contrast, HomeOmnibridge.migrateTo_3_3_0 called by the same EOA:
      reverted: HomeOmnibridge.migrateTo_3_3_0 requires msg.sender == address(this)
RESULT: VULNERABLE
```

**PnL:** entrada X = 0 (sólo ~214k gas) → salida Y = **7.500.000 USDC + 2.250.000 USDT** =
`mediatorBalance − minCash` de cada token, a costa de los depósitos de terceros. No hay flash
loan, ni rol, ni `vm.prank(admin)`: la tx del atacante es la única firma involucrada.
El daño colateral es permanente incluso si el atacante devolviera los fondos: `mediatorBalance`
queda intacto mientras la liquidez física desaparece, y el `tokenFactory` y el
`interestImplementation` del mediador son del atacante (los depósitos futuros se invierten en su
contrato y los tokens puenteados nuevos se despliegan con su imagen).

### 4.5 Remediación

```solidity
function migrateTo_3_3_0(address _tokenFactory, address _interestImplementation) external {
    require(msg.sender == address(this));   // como en HomeOmnibridge
    bytes32 upgradeStorage = 0xd814b1d7…50cc;
    require(!boolStorage[upgradeStorage]);
    ...
}
```

- Si el flag ya está consumido: **eliminar la función** en la próxima implementación (no aporta nada
  y una futura migración de storage/`boolStorage` podría volver a abrirla).
- Mientras tanto: asegurar que el flag esté en `true` (ver §4.3) y monitorizar cualquier
  `InterestUpdated`/`Transfer` inesperado del mediador.

---

## 5. H-3 — `InterestConnector.invest()` es permissionless (informativo, descartado como crítico)

`contracts/upgradeable_contracts/components/common/InterestConnector.sol:82-95` no tiene `onlyOwner`:
cualquiera puede empujar `mediatorBalance − invested − minCash` del mediador hacia
`interestImplementation(_token)` y llamar a `impl.invest`. La implementación está fijada por el owner
(`_setInterestImplementation` exige `isInterestSupported`), la cantidad se deriva de la contabilidad
interna (no del saldo real, por lo que no se pueden barrer los tokens “forzados”), y `impl.invest` es
`onlyMediator`. No hay ganancia para el llamante ni pérdida de fondos: **no crítico**. Se documenta
porque es una llamada sin permisos que toca inventario ajeno (`safeTransfer` + callback externo) y
conviene restringirla igualmente.

## 6. H-4 — Falso positivo del umbral `/63` (informativo)

`require(gasleft() > gasBefore / 63)` (`BasicOmnibridge.sol:433`) también rechaza a un callee que
se autorrevierte tras quemar todo el gas que recibió (`assert`, bucle). El resultado es un mensaje
*fallido* en vez de *ejecutado*: los tokens siguen en el mediador y `requestFailedMessageFix`
funciona (verificado en `poc/poc1.js current`). Es el lado seguro del compromiso, sin impacto en
fondos.

---

## 7. Descartados explícitamente (con el motivo)

| Vector revisado | Dónde | Por qué NO es crítico |
|---|---|---|
| `minPerTx()` devuelve 1 wei para todo token registrado (cambio de gobernanza v3.3.1) | `components/common/TokensBridgeLimits.sol:88-98` (e `isTokenRegistered` en `:23`) | `withinLimit` sigue exigiendo `amount <= maxPerTx` y `totalSpentPerDay + amount <= dailyLimit`; `isTokenRegistered` sigue siendo `minPerTx > 0`. Sólo permite dust (fee=0 por truncamiento), sin impacto contable. |
| Fee manager: redondeo del remanente a una cuenta “aleatoria” (`blockhash`) | `OmnibridgeFeeManager.sol:211-250` (`getRandomAccount`) | El remanente es `< rewardAddresses.length` (≤ 50 wei) y sólo decide *quién* recibe dust. `distributeFee` es `onlyMediator`. |
| `claimTokens`, `claimTokensFromTokenContract`, `fixMediatorBalance` | `BasicOmnibridge.sol:228-290` | `onlyIfUpgradeabilityOwner` (owner del proxy); `fixMediatorBalance` está acotado por `maxAvailablePerTx` y `addTotalSpentPerDay`. |
| `setCustomTokenAddressPair` | `BasicOmnibridge.sol:203` | `onlyOwner` + mint/burn de 1 wei como prueba. |
| `TokenFactory.deploy` permissionless | `TokenFactory.sol:57-66` | Despliega un `TokenProxy` cuyo owner es el llamante; no toca pares registrados ni fondos del puente. |
| Registro de tokens en `handleBridgedTokens` con `token == address(0)` | `BasicOmnibridge.sol:96-120` | `_getMinterFor(0).safeMint` revierte al decodificar retorno vacío; no hay acuñación. |
| Replay / mensajes anidados en el AMB | `BasicForeignAMB.sol:80-135`, `MessageProcessor.sol:196-247` | `relayedMessages`, `require(messageId() == 0)` (no reentrada), `_isMessageVersionValid`, `_isDestinationChainIdValid`; firmas sobre el blob completo (4-de-7). |
| `upgradeTo` / `upgradeToAndCall` | `OwnedUpgradeabilityProxy.sol` | `onlyUpgradeabilityOwner` (Safe 0x42F3…/0x7a48…). |
| `initialize` de los mediadores | `Ownable.sol:34-43` | `onlyRelevantSender`: sólo el `upgradeabilityOwner` del proxy o `address(this)`. |
| `_prepareMessage` / `_releaseTokens` / fees: conservación de valor | `BasicOmnibridge.sol:300-360`, `HomeOmnibridge.sol:98-170`, `ForeignOmnibridge.sol:103-200` | Verificado en las 4 direcciones (nativo/bridged × home/foreign): entrada `_value` = `fee + valueToBridge`; `mediatorBalance` se incrementa/decrementa exactamente por lo que entra/sale; el camino `fixFailedMessage` devuelve `messageValue`. |
| `relayTokens` con token fee-on-transfer | `TokensRelayer.sol:95-125` | Usa `balanceDiff` y exige `balanceDiff <= _value`; el `lock` evita el doble `passMessage` del callback ERC677. |
| Interés AAVE/Compound (`payInterest`, `claimAaveAndPay`, `_releaseTokens` con `investedAmount`) | `AAVEInterestERC20.sol`, `CompoundInterestERC20.sol`, `ForeignOmnibridge.sol:150-200` | `payInterest` es `onlyEOA` y paga sólo al `interestReceiver` configurado; el riesgo de manipulación de precio ya fue aceptado por el cliente (ChainSecurity 2021, High, parcialmente corregido). |
| DoS por recompensa que revierte (p. ej. USDC blacklist) | `OmnibridgeFeeManager.distributeFee` (`:211`) | Configuración del owner; no hay apropiación de valor. |

---

## 8. Invariantes verificados

1. **Conservación por dirección**: `mediatorBalance(t)` cambia exactamente con el inventario bloqueado; las 4 rutas (`_prepareMessage`, `_releaseTokens` home/foreign, `executeActionOnFixedTokens`) cuadran con el fee.
2. **Único camino de acuñación**: `safeMint` sólo desde `_releaseTokens`/`_distributeFee` (mediador como owner de los `TokenProxy`); `_getMinterFor` resuelve STAKE → `TokenMinter 0x857DD0…560d`.
3. **Autorización de entrada**: `onlyMediator` = `msg.sender == bridge` **y** `bridge.messageSender() == mediatorContractOnOtherSide()`.
4. **No reentrada de ejecución**: `lock()` durante `_relayTokens`, `require(!lock())` en `_handleTokens`, `require(messageId() == 0)` en el AMB.
5. **Idempotencia de rollback**: `setMessageFixed` + `require(!messageFixed)` y `!messageCallStatus`/`failedMessageReceiver`/`failedMessageSender` en `requestFailedMessageFix`.
6. **Límites**: `withinLimit`/`withinExecutionLimit` en todos los entrypoints que mueven valor, con escalado por decimales (`_initializeTokenBridgeLimits`).
7. **Callback**: con el fix, un callback que no puede completarse nunca deja el mensaje en estado “ejecutado”.

---

## 9. Registro de auditoría

### 9.1 Repos clonados (commit exacto)

```
gnosischain/omnibridge                  009202cf2b9eeccbeabaa34d815fea76b88f4dea   (== HEAD de este fork)
poanetwork/omnibridge                   c814f686487c50462b132b9691fd77cc2de237d3   (v1.1.0)
poanetwork/tokenbridge-contracts        908a48107919d4ab127f9af07d44d47eac91547e   (v6.0.0, AMB)
crosschain-alliance/tokenbridge-contracts 4787340                                 (Hashi)
poanetwork/tokenbridge                  961b12b9f3545830a04044e109762277efcea6ef   (monorepo + audit/*.pdf)
gnosischain/tokenbridge                 19804a8435e14a723792715cda594b08a43ca5b3
gnosischain/bridge-validator            44284a4b06245ba63685bd4903177381e70b6f3b
lib/forge-std (submodule)               v1.7.6
```

### 9.2 Archivos de configuración / despliegue inspeccionados

`AGENT.md`, `README.md`, `foundry.toml`, `truffle-config.js`, `deploy/.env.example`,
`deploy/README.md`, `deploy/src/omnibridge/{home,foreign,initializeHome,initializeForeign,preDeploy}.js`,
`deploy/src/constants.js`, `script/DeployOmnibridge.s.sol`, `script/UpgradeOmnibridge.s.sol`,
`script/base/*`, `foundry-scripts/*`, `precompiled/{ERC677BridgeToken,PermittableToken}.json`,
`precompiled/PermittableToken_flat.sol`, `ci/mediators-changed.sh`, `ci/tenderly-vnets.sh`,
`test-e2e/base/E2EBase.sol`, `test-e2e/Upgrade.t.sol`, `docs/basicomnibridge-fix.md`, `verify.sh`,
`audit/*` (ChainSecurity 2021 OmniBridge 1.1.0 / AMB 6.0.0, Quantstamp, PepperSec, SmartDec).

### 9.3 Tests / PoCs ejecutados

```bash
# Entorno: sin forge (los binarios de foundry se descargan de objects.githubusercontent.com, host
# no permitido en este sandbox). Se compiló con solc-js 0.7.5 y se ejecutó sobre ganache 7.9.2,
# con los mismos settings que foundry.toml: optimizer 200, evmVersion istanbul.
cd poc && npm install        # solc 0.7.5, ganache 7.9.2, web3 1.3.1, @openzeppelin/contracts 3.2.2-solc-0.7
node make-prefix.js          # reconstruye la versión v6 de _receiverCallback (la desplegada)
node compile.js              # artifacts-current.json (este repo) + artifacts-prefix.json

node poc1.js prefix          # → RESULT: VULNERABLE ... grief window [115000, 155000]
node poc1.js current         # → RESULT: no grief window ... requestFailedMessageFix: accepted
node poc2.js                 # → RESULT: VULNERABLE ... 7.500.000 USDC + 2.250.000 USDT moved
```

Salidas completas: `poc/README.md` (§ resultados) y las transcripciones en §3.3, §3.4 y §4.4.
El test de regresión del propio repo (`foundry-tests/BasicOmnibridgeFix.t.sol`) se revisó
estáticamente y su lógica coincide con lo reproducido aquí (bandas de gas, `executeSignatures` vs
`safe*`, recuperabilidad); requiere fork de mainnet y `forge`, no disponibles en este entorno.

### 9.4 Repos bloqueados / no accesibles

- Ninguno privado en la ruta in-scope. No hay repos de la fundación inaccesibles.
- **Limitación de entorno:** no se pudo descargar el binario de Foundry (`github.com` → redirección a
  `objects.githubusercontent.com`, bloqueado). Los PoCs se ejecutaron con solc-js + ganache; el
  harness queda en `poc/` para re-ejecutarlo con `forge` en CI.
- Los valores on-chain leídos el 2026-11-06 provienen de `AGENT.md` (documentados por el equipo del
  repo); **no** se usó RPC en esta auditoría. El único dato on-chain que decide H-2 (§4.3) se indica
  con el slot exacto para leerlo.
