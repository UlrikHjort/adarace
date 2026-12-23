--  AdaRace: a driving simulator in Ada
--  Copyright (c) 2026 Ulrik Hørlyk Hjort
--  SPDX-License-Identifier: MIT
--
with Ada.Strings.Fixed;

with Glib;
with Gtk.Box;
with Gtk.Button;
with Gtk.Combo_Box;
with Gtk.Combo_Box_Text;
with Gtk.Grid;
with Gtk.Label;
with Gtk.Widget;

with Career;
with Session;
with Track;
with Vehicle;

package body Records_Panel is

   use Glib;

   Closed : Closer;

   Box : Gtk.Box.Gtk_Box;
   Conditions : Gtk.Combo_Box_Text.Gtk_Combo_Box_Text;
   Times : array (Track.Track_Id, Vehicle.Car_Kind) of Gtk.Label.Gtk_Label;
   Places : array (Career.Tier) of Gtk.Label.Gtk_Label;
   Shown : Boolean := False;

   --  "Nordic GT 420 (road)" is "Nordic GT 420" here
   function Short (Name : String) return String is
      P : constant Natural := Ada.Strings.Fixed.Index (Name, " (");
   begin
      return (if P > 0 then Name (Name'First .. P - 1) else Name);
   end Short;

   function Clock (T : Float) return String is
      Ms : constant Natural := Natural (T * 1000.0);
      function Digit (N : Natural) return Character is (Character'Val (48 + N mod 10));
      Sec : constant Natural := (Ms / 1000) mod 60;
   begin
      return Ada.Strings.Fixed.Trim (Natural'Image (Ms / 60_000), Ada.Strings.Both) & ":"
        & Digit (Sec / 10) & Digit (Sec) & "."
        & Digit (Ms / 100) & Digit (Ms / 10) & Digit (Ms);
   end Clock;

   function Best (T : Track.Track_Id; K : Vehicle.Car_Kind) return Float is
      use Session;
      R : Float := 0.0;
   begin
      case Conditions.Get_Active is
         when 1 => return Record_Time (T, K, Rain, Summer);
         when 2 => return Record_Time (T, K, Fog, Summer);
         when 3 => return Record_Time (T, K, Snowing, Summer);
         when 4 =>
            --  Winter, whatever fell
            for W in Weather_Kind loop
               declare
                  One : constant Float := Record_Time (T, K, W, Winter);
               begin
                  if One > 0.0 and then (R = 0.0 or else One < R) then
                     R := One;
                  end if;
               end;
            end loop;
            return R;
         when others => return Record_Time (T, K, Clear, Summer);
      end case;
   end Best;

   procedure Fill is
   begin
      for T in 1 .. Track.Track_Count loop
         for K in Vehicle.Car_Kind loop
            declare
               B : constant Float := Best (T, K);
            begin
               Times (T, K).Set_Text (if B > 0.0 then Clock (B) else "-");
            end;
         end loop;
      end loop;
      Career.Load;
      for T in Career.Tier loop
         declare
            P : constant Natural := Career.Best_Place (T);
         begin
            Places (T).Set_Text
              (if P > 0 then "best place:" & P'Image
               elsif T <= Career.Reached then "open, not yet driven"
               else "not yet open");
         end;
      end loop;
   end Fill;

   procedure Changed (Self : access Gtk.Combo_Box.Gtk_Combo_Box_Record'Class) is
      pragma Unreferenced (Self);
   begin
      if Shown then
         Fill;
      end if;
   end Changed;

   procedure Close is
   begin
      Shown := False;
      Box.Hide;
      Closed.all;
   end Close;

   procedure Close_Clicked (Self : access Gtk.Button.Gtk_Button_Record'Class) is
      pragma Unreferenced (Self);
   begin
      Close;
   end Close_Clicked;

   procedure Hide_At_Start is
   begin
      Box.Hide;
   end Hide_At_Start;

   procedure Open is
   begin
      Shown := True;
      Fill;
      Box.Show;
   end Open;

   function Is_Open return Boolean is (Shown);

   procedure Build (Over : not null access Gtk.Overlay.Gtk_Overlay_Record'Class;
                    On_Close : Closer)
   is
      Grid, Ladder : Gtk.Grid.Gtk_Grid;
      Done : Gtk.Button.Gtk_Button;

      procedure Title (Text : String) is
         L : Gtk.Label.Gtk_Label;
      begin
         Gtk.Label.Gtk_New (L, Text);
         L.Set_Name ("sub");
         L.Set_Halign (Gtk.Widget.Align_Start);
         Box.Pack_Start (L, False, False);
      end Title;

      procedure Cell (G : Gtk.Grid.Gtk_Grid; L : out Gtk.Label.Gtk_Label; Text : String;
                      X, Y : Gint; Right : Boolean := False) is
      begin
         Gtk.Label.Gtk_New (L, Text);
         L.Set_Halign (if Right then Gtk.Widget.Align_End else Gtk.Widget.Align_Start);
         G.Attach (L, X, Y);
      end Cell;
      L : Gtk.Label.Gtk_Label;
   begin
      Closed := On_Close;
      Gtk.Box.Gtk_New_Vbox (Box, False, 10);
      Box.Set_Name ("menu");
      Box.Set_Halign (Gtk.Widget.Align_Center);
      Box.Set_Valign (Gtk.Widget.Align_Center);

      Title ("BEST LAPS");
      Gtk.Combo_Box_Text.Gtk_New (Conditions);
      Conditions.Append_Text ("Dry");
      Conditions.Append_Text ("Rain");
      Conditions.Append_Text ("Fog");
      Conditions.Append_Text ("Snow");
      Conditions.Append_Text ("Winter");
      Conditions.Set_Active (0);
      Conditions.Set_Halign (Gtk.Widget.Align_Start);
      Conditions.On_Changed (Changed'Access);
      Box.Pack_Start (Conditions, False, False);

      Gtk.Grid.Gtk_New (Grid);
      Grid.Set_Row_Spacing (6);
      Grid.Set_Column_Spacing (22);
      Box.Pack_Start (Grid, False, False);
      for K in Vehicle.Car_Kind loop
         Cell (Grid, L, Short (Vehicle.Name (K)), Vehicle.Car_Kind'Pos (K) + 1, 0, Right => True);
      end loop;
      for T in 1 .. Track.Track_Count loop
         Cell (Grid, L, Short (Track.Name (T)), 0, Gint (T));
         for K in Vehicle.Car_Kind loop
            Cell (Grid, Times (T, K), "-", Vehicle.Car_Kind'Pos (K) + 1, Gint (T), Right => True);
         end loop;
      end loop;

      Title ("CAREER");
      Gtk.Grid.Gtk_New (Ladder);
      Ladder.Set_Row_Spacing (4);
      Ladder.Set_Column_Spacing (22);
      Box.Pack_Start (Ladder, False, False);
      for T in Career.Tier loop
         Cell (Ladder, L, Ada.Strings.Fixed.Trim (T'Image, Ada.Strings.Both) & "  " & Career.Series (T),
               0, Gint (T));
         Cell (Ladder, L, Short (Vehicle.Name (Career.Kind (T))), 1, Gint (T));
         Cell (Ladder, Places (T), "", 2, Gint (T));
      end loop;

      Gtk.Button.Gtk_New (Done, "Back (Esc)");
      Done.On_Clicked (Close_Clicked'Access);
      Box.Pack_Start (Done, False, False);
      Over.Add_Overlay (Box);
   end Build;

end Records_Panel;
