pragma solidity 0.7.5;
pragma abicoder v2;

/**
 * @dev Faithful-enough model of the AMB Foreign side for local PoCs (no fork / no RPC).
 * Mirrors contracts/upgradeable_contracts/arbitrary_message/BasicForeignAMB.sol +
 * MessageProcessor.sol from poanetwork/tokenbridge-contracts v6.0.0 (908a481):
 *   - the caller of executeSignatures* chooses the gas forwarded to the mediator
 *     (safeExecuteSignaturesWithGasLimit) or sets it in the message header (executeSignatures);
 *   - EIP-150 pre-check `_gas == 0xffffffff || gasleft()*63/64 > _gas`;
 *   - `executeSignatures` records the failure and does not revert, the safe* variants revert;
 *   - relayedMessages / messageCallStatus / failedMessage{Sender,Receiver,DataHash} are kept so
 *     FailedMessagesProcessor.requestFailedMessageFix can be exercised.
 * Signature verification is intentionally omitted (the message is treated as already signed by
 * the validators); that is the only part of the AMB that this PoC does not model.
 */
contract MockAMB {
    uint256 public immutable maxGasPerTx;

    address public messageSender;
    bytes32 public messageId;
    uint256 public messageSourceChainId;

    mapping(bytes32 => bool) public relayedMessages;
    mapping(bytes32 => bool) public messageCallStatus;
    mapping(bytes32 => address) public failedMessageSender;
    mapping(bytes32 => address) public failedMessageReceiver;
    mapping(bytes32 => bytes32) public failedMessageDataHash;

    uint256 public nonce;

    event MockedEvent(bytes32 indexed messageId, address executor, uint8 dataType, bytes data, uint256 gas);

    constructor(uint256 _maxGasPerTx) {
        maxGasPerTx = _maxGasPerTx;
    }

    // ---- outbound (mediator -> other side) ----
    function requireToPassMessage(
        address _contract,
        bytes calldata _data,
        uint256 _gas
    ) external returns (bytes32) {
        return _sendMessage(_contract, _data, _gas, 0x00);
    }

    function requireToConfirmMessage(
        address _contract,
        bytes calldata _data,
        uint256 _gas
    ) external returns (bytes32) {
        return _sendMessage(_contract, _data, _gas, 0x80);
    }

    function _sendMessage(
        address _contract,
        bytes calldata _data,
        uint256 _gas,
        uint8 _dataType
    ) internal returns (bytes32) {
        require(messageId == bytes32(0));
        bytes32 _messageId = bytes32(uint256(0x11223344 << 224)) | bytes32(nonce);
        nonce += 1;
        emit MockedEvent(_messageId, _contract, _dataType, _data, _gas);
        return _messageId;
    }

    function sourceChainId() external pure returns (uint256) {
        return 1;
    }

    // ---- inbound (other side -> mediator) ----
    // envelope: abi.encode(bytes32 messageId, address sender, address executor, uint32 gasLimit, bytes data)
    function envelope(
        bytes32 _messageId,
        address _sender,
        address _executor,
        uint32 _gasLimit,
        bytes calldata _data
    ) external pure returns (bytes memory) {
        return abi.encode(_messageId, _sender, _executor, _gasLimit, _data);
    }

    function executeSignatures(bytes calldata _envelope, bytes calldata) external {
        (bytes32 id, address sender, address executor, uint32 gasLimit, bytes memory data) =
            abi.decode(_envelope, (bytes32, address, address, uint32, bytes));
        _execute(id, sender, executor, gasLimit, data, false);
    }

    function safeExecuteSignatures(bytes calldata _envelope, bytes calldata) external {
        (bytes32 id, address sender, address executor, uint32 gasLimit, bytes memory data) =
            abi.decode(_envelope, (bytes32, address, address, uint32, bytes));
        _execute(id, sender, executor, gasLimit, data, true);
    }

    function safeExecuteSignaturesWithGasLimit(
        bytes calldata _envelope,
        bytes calldata,
        uint32 _gas
    ) external {
        (bytes32 id, address sender, address executor, , bytes memory data) =
            abi.decode(_envelope, (bytes32, address, address, uint32, bytes));
        _execute(id, sender, executor, _gas, data, true);
    }

    function safeExecuteSignaturesWithAutoGasLimit(bytes calldata _envelope, bytes calldata) external {
        (bytes32 id, address sender, address executor, , bytes memory data) =
            abi.decode(_envelope, (bytes32, address, address, uint32, bytes));
        _execute(id, sender, executor, 0xffffffff, data, true);
    }

    function _execute(
        bytes32 _messageId,
        address _sender,
        address _executor,
        uint256 _gas,
        bytes memory _data,
        bool _safe
    ) internal {
        require(!relayedMessages[_messageId]);
        relayedMessages[_messageId] = true;

        require(messageId == bytes32(0));
        messageSender = _sender;
        messageId = _messageId;
        messageSourceChainId = 1;

        // same pre-check as MessageProcessor._passMessage
        require(_gas == 0xffffffff || (gasleft() * 63) / 64 > _gas);

        (bool status, ) = _executor.call{ gas: _gas }(_data);

        messageCallStatus[_messageId] = status;
        if (!status) {
            failedMessageDataHash[_messageId] = keccak256(_data);
            failedMessageReceiver[_messageId] = _executor;
            failedMessageSender[_messageId] = _sender;
        }

        messageSender = address(0);
        messageId = bytes32(0);
        messageSourceChainId = 0;

        // BasicForeignAMB._validateExecutionStatus
        require(status || !_safe);
    }
}
