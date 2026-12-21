import {
  Album,
  Artist,
  artistsDisplay,
  Playlist,
  Section,
  Show,
  Station,
  Track
} from '../model/MusicModels';
import { ThemeTokens } from '../common/ThemeTokens';
import { MotionTokens } from '../common/MotionTokens';
import { I18n } from '../common/I18n';
import { AppStore } from '../store/AppStore';
import { CoverArt } from './CoverArt';

@ComponentV2
export struct AlbumCard {
  @Param @Require album: Album;
  @Param cardWidth: number = 148;
  @Event onTap: () => void = () => {};

  @Local pressed: boolean = false;
  private store: AppStore = AppStore.instance();

  private subtitle(): string {
    const a = artistsDisplay(this.album.artists);
    if (a.length > 0) {
      return a;
    }
    return this.album.released ?? '';
  }

  build() {
    Column({ space: 8 }) {
      CoverArt({
        url: this.album.imageUrl,
        artSize: this.cardWidth,
        radius: ThemeTokens.RADIUS_MD,
        elevated: true,
        fallbackSeed: this.album.id + this.album.name,
        fallbackIcon: $r('sys.symbol.opticaldisc')
      })

      Column({ space: 2 }) {
        Text(this.album.name)
          .fontSize(ThemeTokens.FONT_BODY)
          .fontWeight(600)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        if (this.subtitle().length > 0) {
          Text(this.subtitle())
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width(this.cardWidth)
    .scale({ x: this.pressed ? 0.96 : 1, y: this.pressed ? 0.96 : 1 })
    .animation({
      duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_MICRO,
      curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
    })
    .onTouch((e: TouchEvent) => {
      if (e.type === TouchType.Down) {
        this.pressed = true;
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick(() => this.onTap())
  }
}

@ComponentV2
export struct PlaylistCard {
  @Param @Require playlist: Playlist;
  @Param cardWidth: number = 148;
  @Event onTap: () => void = () => {};

  @Local pressed: boolean = false;
  private store: AppStore = AppStore.instance();

  private subtitle(): string {
    if (this.playlist.owner && this.playlist.owner.length > 0) {
      return this.playlist.owner;
    }
    if (this.playlist.trackCount !== undefined && this.playlist.trackCount > 0) {
      return `${this.playlist.trackCount} ${I18n.t('common.tracksCount')}`;
    }
    return this.playlist.description ?? '';
  }

  build() {
    Column({ space: 8 }) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        CoverArt({
          url: this.playlist.imageUrl,
          artSize: this.cardWidth,
          radius: ThemeTokens.RADIUS_MD,
          elevated: true,
          fallbackSeed: this.playlist.id + this.playlist.name,
          fallbackIcon: $r('sys.symbol.music_note_list')
        })

        if (this.playlist.trackCount !== undefined && this.playlist.trackCount > 0) {
          Text(`${this.playlist.trackCount}`)
            .fontSize(ThemeTokens.FONT_MICRO)
            .fontWeight(600)
            .fontColor('#FFFFFF')
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(ThemeTokens.RADIUS_PILL)
            .backgroundColor('#8F000000')
            .border({ width: 0.8, color: '#38FFFFFF' })
            .margin({ right: 8, bottom: 8 })
        }
      }

      Column({ space: 2 }) {
        Text(this.playlist.name)
          .fontSize(ThemeTokens.FONT_BODY)
          .fontWeight(600)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        if (this.subtitle().length > 0) {
          Text(this.subtitle())
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width(this.cardWidth)
    .scale({ x: this.pressed ? 0.96 : 1, y: this.pressed ? 0.96 : 1 })
    .animation({
      duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_MICRO,
      curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
    })
    .onTouch((e: TouchEvent) => {
      if (e.type === TouchType.Down) {
        this.pressed = true;
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick(() => this.onTap())
  }
}

@ComponentV2
export struct ArtistAvatarCard {
  @Param @Require artist: Artist;
  @Param avatarSize: number = 112;
  @Event onTap: () => void = () => {};

  @Local pressed: boolean = false;
  private store: AppStore = AppStore.instance();

  build() {
    Column({ space: 8 }) {
      CoverArt({
        url: this.artist.imageUrl,
        artSize: this.avatarSize,
        circular: true,
        elevated: true,
        fallbackSeed: this.artist.id + this.artist.name,
        fallbackIcon: $r('sys.symbol.person')
      })

      Text(this.artist.name)
        .fontSize(ThemeTokens.FONT_BODY)
        .fontWeight(600)
        .fontColor($r('app.color.text_primary'))
        .textAlign(TextAlign.Center)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width(this.avatarSize + 10)
    }
    .alignItems(HorizontalAlign.Center)
    .scale({ x: this.pressed ? 0.95 : 1, y: this.pressed ? 0.95 : 1 })
    .animation({
      duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_MICRO,
      curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
    })
    .onTouch((e: TouchEvent) => {
      if (e.type === TouchType.Down) {
        this.pressed = true;
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick(() => this.onTap())
  }
}

@ComponentV2
export struct ShowCard {
  @Param @Require show: Show;
  @Param cardWidth: number = 148;
  @Event onTap: () => void = () => {};

  @Local pressed: boolean = false;
  private store: AppStore = AppStore.instance();

  build() {
    Column({ space: 8 }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        CoverArt({
          url: this.show.imageUrl,
          artSize: this.cardWidth,
          radius: ThemeTokens.RADIUS_MD,
          elevated: true,
          fallbackSeed: this.show.id + this.show.name,
          fallbackIcon: $r('sys.symbol.music_mic')
        })

        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph($r('sys.symbol.music_mic'))
            .fontSize(12)
            .fontColor(['#FFFFFF'])
        }
        .width(26)
        .height(26)
        .borderRadius(13)
        .backgroundColor('#8F000000')
        .border({ width: 0.8, color: '#38FFFFFF' })
        .margin({ top: 8, right: 8 })
      }

      Column({ space: 2 }) {
        Text(this.show.name)
          .fontSize(ThemeTokens.FONT_BODY)
          .fontWeight(600)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        if (this.show.publisher && this.show.publisher.length > 0) {
          Text(this.show.publisher)
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width(this.cardWidth)
    .scale({ x: this.pressed ? 0.96 : 1, y: this.pressed ? 0.96 : 1 })
    .animation({
      duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_MICRO,
      curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
    })
    .onTouch((e: TouchEvent) => {
      if (e.type === TouchType.Down) {
        this.pressed = true;
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick(() => this.onTap())
  }
}

@ComponentV2
export struct StationCard {
  @Param @Require station: Station;
  @Param cardWidth: number = 172;
  @Param compact: boolean = false;
  @Event onTap: () => void = () => {};

  @Local pressed: boolean = false;
  private store: AppStore = AppStore.instance();

  private colors(): [string, string] {
    return ThemeTokens.ambientGradientFor(this.station.id + this.station.name);
  }

  private isActiveRadio(): boolean {
    return this.store.radioName.length > 0 && this.store.radioName === this.station.name;
  }

  @Builder
  StationBadge(iconSize: number) {
    Stack({ alignContent: Alignment.Center }) {
      if (this.station.imageUrl && this.station.imageUrl.length > 0) {
        CoverArt({
          url: this.station.imageUrl,
          artSize: iconSize,
          radius: ThemeTokens.RADIUS_SM,
          fallbackSeed: this.station.id,
          fallbackIcon: $r('sys.symbol.dot_radiowaves_left_and_right')
        })
      } else {
        SymbolGlyph($r('sys.symbol.dot_radiowaves_left_and_right'))
          .fontSize(Math.round(iconSize * 0.45))
          .fontColor(['#FFF0F3'])
      }
    }
    .width(iconSize)
    .height(iconSize)
    .borderRadius(ThemeTokens.RADIUS_SM)
    .backgroundColor('#28FFFFFF')
    .border({ width: 0.6, color: '#26FFFFFF' })
  }

  @Builder
  StationPlayButton() {
    Stack({ alignContent: Alignment.Center }) {
      SymbolGlyph($r('sys.symbol.play_fill'))
        .fontSize(14)
        .fontColor(['#141013'])
    }
    .width(34)
    .height(34)
    .borderRadius(17)
    .backgroundColor('#FFFFFF')
    .shadow({
      radius: 10,
      color: '#30000000',
      offsetX: 0,
      offsetY: 3
    })
  }

  @Builder
  StationTextMeta() {
    Column({ space: 3 }) {
      Row({ space: 6 }) {
        Text(this.station.name)
          .fontSize(ThemeTokens.FONT_SUBTITLE)
          .fontWeight(600)
          .fontColor('#FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        if (this.isActiveRadio()) {
          SymbolGlyph($r('sys.symbol.dot_radiowaves_left_and_right'))
            .fontSize(14)
            .fontColor([ThemeTokens.ACCENT_DARK])
        }
      }
      .width('100%')

      if (this.station.description && this.station.description.length > 0) {
        Text(this.station.description)
          .fontSize(ThemeTokens.FONT_CAPTION)
          .fontColor('#CCFFFFFF')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      if (this.compact) {
        // Vertical bento card for 2/3-column grids so titles & descriptions always get the full card width
        Column({ space: 10 }) {
          Row() {
            this.StationBadge(44)
            Blank()
            this.StationPlayButton()
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          this.StationTextMeta()
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      } else {
        Row({ space: 12 }) {
          this.StationBadge(56)
          Column() {
            this.StationTextMeta()
          }
          .layoutWeight(1)
          this.StationPlayButton()
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
    }
    .width(this.cardWidth > 0 ? this.cardWidth : '100%')
    .padding(12)
    .borderRadius(ThemeTokens.RADIUS_LG)
    .linearGradient({
      angle: 135,
      colors: [
        [this.colors()[0], 0.0],
        [this.colors()[1], 1.0]
      ]
    })
    .border({
      width: this.isActiveRadio() ? 1.5 : 0.8,
      color: this.isActiveRadio() ? ThemeTokens.ACCENT_DARK : '#2EFFFFFF'
    })
    .shadow({
      radius: 18,
      color: ThemeTokens.glassShadowColor(this.store.isDark),
      offsetX: 0,
      offsetY: 6
    })
    .scale({ x: this.pressed ? 0.97 : 1, y: this.pressed ? 0.97 : 1 })
    .animation({
      duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_MICRO,
      curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
    })
    .onTouch((e: TouchEvent) => {
      if (e.type === TouchType.Down) {
        this.pressed = true;
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick(() => this.onTap())
  }
}

/**
 * Editorial Crimson-Ambient Glass Hero Daily Feature Card for Home sections[0] with tracks,
 * featuring a clean peeking grooved vinyl disc accent behind the sleeve and frosted track rows.
 */
@ComponentV2
export struct DailyFeatureCard {
  @Param @Require section: Section;
  @Event onPlayAll: () => void = () => {};
  @Event onOpenAll: () => void = () => {};

  @Local pressed: boolean = false;
  private store: AppStore = AppStore.instance();

  private tracks(): Track[] {
    return this.section.tracks ?? [];
  }

  private leadCover(): string {
    const list = this.tracks();
    for (let i = 0; i < list.length; i++) {
      const img = list[i].album?.imageUrl;
      if (img && img.length > 0) {
        return img;
      }
    }
    return '';
  }

  private previewTracks(): Track[] {
    return this.tracks().slice(0, 3);
  }

  private gradientColors(): [string, string] {
    return ThemeTokens.ambientGradientFor((this.section.title ?? 'daily') + this.tracks().length);
  }

  build() {
    Column({ space: 14 }) {
      Row({ space: 18 }) {
        // Sleeve + peeking circular vinyl disc (pure borderRadius(999), zero Circle().fill warnings)
        Stack({ alignContent: Alignment.Start }) {
          Stack({ alignContent: Alignment.Center }) {
            // Outer vinyl disc
            Column()
              .width(88)
              .height(88)
              .borderRadius(999)
              .backgroundColor('#131114')
              .border({ width: 1, color: '#38FFFFFF' })

            // Outer groove ring
            Column()
              .width(72)
              .height(72)
              .borderRadius(999)
              .border({ width: 0.7, color: '#1EFFFFFF' })

            // Inner groove ring
            Column()
              .width(54)
              .height(54)
              .borderRadius(999)
              .border({ width: 0.7, color: '#18FFFFFF' })

            // Crimson-rose center label
            Column()
              .width(28)
              .height(28)
              .borderRadius(999)
              .linearGradient({
                angle: 135,
                colors: [
                  [ThemeTokens.ACCENT_DARK, 0.0],
                  ['#B51632', 1.0]
                ]
              })

            // Center spindle hole
            Column()
              .width(7)
              .height(7)
              .borderRadius(999)
              .backgroundColor('#12080B')
          }
          .width(82)
          .height(82)
          .margin({ left: 30 })

          CoverArt({
            url: this.leadCover(),
            artSize: 90,
            radius: ThemeTokens.RADIUS_MD,
            elevated: true,
            fallbackSeed: this.section.title ?? 'daily'
          })
        }
        .width(114)
        .height(92)

        Column({ space: 6 }) {
          Text(this.section.title && this.section.title.length > 0 ? this.section.title : I18n.t('nav.home'))
            .fontSize(ThemeTokens.FONT_TITLE)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Text(this.section.subtitle && this.section.subtitle.length > 0
            ? this.section.subtitle
            : `${this.tracks().length} ${I18n.t('common.tracksCount')}`)
            .fontSize(ThemeTokens.FONT_CAPTION)
            .fontColor('#D6FFFFFF')
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Row({ space: 7 }) {
            Button({ type: ButtonType.Capsule }) {
              Row({ space: 5 }) {
                SymbolGlyph($r('sys.symbol.play_fill'))
                  .fontSize(12)
                  .fontColor(['#141013'])
                Text(I18n.t('playlist.playAll'))
                  .fontSize(ThemeTokens.FONT_CAPTION)
                  .fontWeight(600)
                  .fontColor('#141013')
                  .maxLines(1)
              }
              .padding({ left: 11, right: 13, top: 7, bottom: 7 })
            }
            .backgroundColor('#FFFFFF')
            .shadow({
              radius: 14,
              color: '#38FFFFFF',
              offsetX: 0,
              offsetY: 4
            })
            .onClick(() => this.onPlayAll())

            Button({ type: ButtonType.Capsule }) {
              Text(I18n.t('home.seeAll'))
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontWeight(600)
                .fontColor('#FFFFFF')
                .maxLines(1)
                .padding({ left: 10, right: 10, top: 7, bottom: 7 })
            }
            .backgroundColor(Color.Transparent)
            .backgroundEffect(ThemeTokens.glassDarkSubtle())
            .border({ width: 0.8, color: '#38FFFFFF' })
            .onClick(() => this.onOpenAll())
          }
          .margin({ top: 4 })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')

      if (this.previewTracks().length > 0) {
        Column({ space: 6 }) {
          ForEach(this.previewTracks(), (t: Track, idx: number) => {
            Row({ space: 10 }) {
              Text(`${idx + 1}`)
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontWeight(600)
                .fontColor('#8CFFFFFF')
                .width(16)
              Text(t.name)
                .fontSize(ThemeTokens.FONT_BODY)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text(artistsDisplay(t.artists))
                .fontSize(ThemeTokens.FONT_CAPTION)
                .fontColor('#B8FFFFFF')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: '42%' })
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(ThemeTokens.RADIUS_SM)
            .backgroundColor('#18FFFFFF')
            .border({ width: 0.6, color: '#20FFFFFF' })
            .onClick(() => {
              this.store.playTracks(this.tracks(), idx);
            })
          }, (t: Track, idx: number) => `daily_${t.id}_${idx}`)
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding(18)
    .borderRadius(ThemeTokens.RADIUS_XL)
    .linearGradient({
      angle: 135,
      colors: [
        ['#5A1828', 0.0],
        [this.gradientColors()[0], 0.45],
        [this.gradientColors()[1], 1.0]
      ]
    })
    .border({
      width: 1,
      color: '#2EFFFFFF'
    })
    .shadow({
      radius: 28,
      color: this.store.isDark ? '#59000000' : '#30240C14',
      offsetX: 0,
      offsetY: 12
    })
    .scale({ x: this.pressed ? 0.99 : 1, y: this.pressed ? 0.99 : 1 })
    .animation({
      duration: this.store.settings.reduceMotion ? 80 : MotionTokens.DURATION_MICRO,
      curve: MotionTokens.snappyCurve(this.store.settings.reduceMotion)
    })
    .onTouch((e: TouchEvent) => {
      if (e.type === TouchType.Down) {
        this.pressed = true;
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick(() => this.onOpenAll())
  }
}
