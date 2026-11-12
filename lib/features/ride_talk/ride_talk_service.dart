import 'dart:async';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/agora_config.dart';

class RideTalkException implements Exception {
  const RideTalkException(this.message);

  final String message;

  @override
  String toString() => message;
}

class RideTalkService {
  RtcEngine? _engine;
  bool _joined = false;
  bool _releasing = false;
  String? _lastJoinToken;
  String? _lastJoinChannel;

  bool get isJoined => _joined;
  String? get lastJoinToken => _lastJoinToken;
  String? get lastJoinChannel => _lastJoinChannel;

  Future<void> joinChannel({required String touringId}) async {
    if (_joined) return;

    final channelId = touringId.trim();
    _lastJoinChannel = channelId;
    _lastJoinToken = null;
    if (channelId.isEmpty) {
      throw const RideTalkException(
        'ID touring tidak tersedia. Buka kembali touring lalu coba lagi.',
      );
    }
    final String token;
    try {
      final setting = await Supabase.instance.client
          .from('app_settings')
          .select('value')
          .eq('key', 'agora_token')
          .maybeSingle()
          .timeout(const Duration(seconds: 15));
      final value = setting?['value'];
      if (value is! String || value.trim().isEmpty) {
        throw StateError('Token Ride Talk belum tersedia');
      }
      token = value.trim();
      _lastJoinToken = token;
    } catch (_) {
      throw const RideTalkException(
        'Gagal memuat konfigurasi Ride Talk, coba lagi',
      );
    }

    final joined = Completer<void>();
    try {
      final engine = createAgoraRtcEngine();
      _engine = engine;
      await engine.initialize(const RtcEngineContext(appId: AgoraConfig.appId));
      engine.registerEventHandler(
        RtcEngineEventHandler(
          onJoinChannelSuccess: (connection, elapsed) {
            _joined = true;
            if (!joined.isCompleted) joined.complete();
          },
          onError: (errorCode, message) {
            if (!joined.isCompleted) {
              joined.completeError(
                RideTalkException(
                  'Agora gagal tersambung ($errorCode): $message',
                ),
              );
            }
          },
        ),
      );
      await engine.enableAudio();
      await engine.muteLocalAudioStream(true);
      await engine.joinChannel(
        token: token,
        channelId: channelId,
        uid: 0,
        options: const ChannelMediaOptions(
          channelProfile: ChannelProfileType.channelProfileCommunication,
          clientRoleType: ClientRoleType.clientRoleBroadcaster,
          publishMicrophoneTrack: true,
          autoSubscribeAudio: true,
        ),
      );
      await joined.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () => throw const RideTalkException(
          'Koneksi Ride Talk habis waktu. Periksa internet lalu coba lagi.',
        ),
      );
    } on RideTalkException {
      await _releaseAfterFailure();
      rethrow;
    } catch (error) {
      await _releaseAfterFailure();
      throw RideTalkException('Gagal masuk ke Ride Talk: $error');
    }
  }

  Future<void> setMicMuted(bool muted) async {
    final engine = _engine;
    if (engine == null || !_joined) {
      throw const RideTalkException('Ride Talk belum tersambung.');
    }
    try {
      await engine.muteLocalAudioStream(muted);
    } catch (error) {
      throw RideTalkException('Gagal mengubah status mikrofon: $error');
    }
  }

  Future<void> leaveChannel() async {
    if (_releasing) return;
    final engine = _engine;
    if (engine == null) return;
    _releasing = true;
    _engine = null;
    _joined = false;
    Object? failure;
    try {
      try {
        await engine.muteLocalAudioStream(true);
      } catch (error) {
        failure = error;
      }
      try {
        await engine.leaveChannel();
      } catch (error) {
        failure ??= error;
      }
    } finally {
      try {
        await engine.release();
      } catch (error) {
        failure ??= error;
      } finally {
        _releasing = false;
      }
    }
    if (failure != null) {
      throw RideTalkException('Gagal menutup Ride Talk: $failure');
    }
  }

  Future<void> _releaseAfterFailure() async {
    final engine = _engine;
    _engine = null;
    _joined = false;
    if (engine == null) return;
    try {
      await engine.leaveChannel();
    } catch (_) {
      // Channel mungkin belum sempat terhubung.
    }
    try {
      await engine.release();
    } catch (_) {
      // Error awal tetap lebih relevan untuk ditampilkan kepada pengguna.
    }
  }
}
